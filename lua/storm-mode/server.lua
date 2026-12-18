-- Storm as an in-process language server for vim.lsp (:help lsp-server)
local M = {}

local Document = require('storm-mode.document')
local Protocol = require('storm-mode.protocol')
local sym = Protocol.sym

M.VERSION = '4.2.0' -- x-release-please-version

---Notifications to the client: `storm/output` `{ text, token? }`, text Storm
---printed for the request with `token`, or for the code `run` started. The
---rest of what Storm prints goes to `window/logMessage`; stderr, and files
---Storm can't open, to `window/showMessage`.
---From the client:
--- - `storm/point` `{ textDocument, position }`: where the cursor is
---Requests from the client (`token`: stream the text Storm prints):
--- - `storm/complete` `{ query, scope }`: names as typed (Names.complete)
--- - `storm/docs` `{ name, scope }`: documentation entries (Names.docs)
--- - `storm/eval` `{ expr, textDocument?, token? }`: `{ text, result, error }`
--- - `storm/run` `{ textDocument, position?, token? }`: the function at
---   `position` (`{ text, result, error }`), or all (`{}` at once; their
---   output comes for no command)
--- - `storm/reload` `{ files, scope }`: `{ text }`; compile errors of the
---   `scope` files are replaced
--- - `storm/repls` `{}`: the REPLs Storm offers
--- - `storm/debug` `{ textDocument, kind }`: `{ text }` (`tree`, `content`, `error`)
--- - `storm/indent` `{ textDocument, line }`: `{ level }` (in 'shiftwidth's) or
---   `{ line, character }` (align with that position), or null

---Milliseconds to wait for Storm's colors before answering a token request
M.color_wait_ms = 500
---Milliseconds Storm is busy with our messages before it's reported ($/progress)
M.busy_ms = 300

---Lines above the cursor searched for the start of a call (signature help)
local SIGNATURE_LINES = 30
---Milliseconds without output from `run` after which it's checked for errors
local RUN_QUIET_MS = 300
---The REPL that `storm/eval` uses; Storm has one per language
local REPL = 'bs'

---Called with every message sent to Storm; for tests and debugging
---@type fun(message: storm-mode.sexp.list)?
M.trace = nil

---@class storm-mode.server: vim.lsp.rpc.PublicClient
---@field pid integer Storm's process id

---An indentation level from Storm's `indent` reply, at least 0
---@param level integer
---@return integer
function M.indent_level(level)
    -- NOTE(workaround): Storm drops the sign of negative levels (TextIndent::level
    -- keeps 29 bits), so -1 arrives as 0x1FFFFFFF: bit 28 set means negative.
    -- Storm means to send at least 0 (Server.cpp: max(0, level)).
    if level >= 0x10000000 then return 0 end
    return level
end

---Storm's id for a document: its buffer number
---@param uri string
---@return integer
local function storm_id(uri) return vim.uri_to_bufnr(uri) end

---Codepoint offset of the cursor in a window showing the buffer, or 0
---@param bufnr integer
---@param doc storm-mode.document
---@return integer
local function cursor_point(bufnr, doc)
    local win = vim.api.nvim_get_current_buf() == bufnr and vim.api.nvim_get_current_win() or vim.fn.bufwinid(bufnr)
    if win == -1 then return 0 end
    local row, col = unpack(vim.api.nvim_win_get_cursor(win))
    local line = vim.api.nvim_buf_get_lines(bufnr, row - 1, row, false)[1] or ''
    return (doc:offset({ line = row - 1, character = vim.str_utfindex(line, 'utf-32', math.min(col, #line), false) }))
end

---A `cmd` for vim.lsp that starts Storm with `argv`
---@param argv string[]
---@return fun(dispatchers: vim.lsp.rpc.Dispatchers): storm-mode.server
function M.cmd(argv)
    return function(dispatchers)
        local codec = Protocol.new() -- symbol ids are per connection
        local received = ''
        local closing = false -- asked to stop
        local exited = false
        local next_id = 0
        ---@type table<integer, storm-mode.document> by Storm id
        local docs = {}
        ---Token requests waiting for Storm's colors, per document
        ---@type table<integer, fun()[]>
        local waiting = {}
        ---@type storm-mode.conversation
        local conversation
        ---@type fun(id?: integer)
        local flush

        local function notify(method, params) dispatchers.notification(method, params) end

        local MessageType = vim.lsp.protocol.MessageType

        ---What Storm prints for no command, logged
        ---@param text string
        local function report(text)
            text = vim.trim(text)
            if text == '' then return end
            local warning = text:lower():find('warning', 1, true)
            notify('window/logMessage', { type = warning and MessageType.Warning or MessageType.Info, message = text })
        end

        ---@param id integer
        local function tokens_ready(id)
            local waiters = waiting[id] or {}
            waiting[id] = nil
            for _, reply in ipairs(waiters) do
                reply()
            end
            return #waiters
        end

        ---Storm's colors: `(color id edit-id start len kind len kind ...)`
        local function on_color(args)
            local id, doc = args[1], docs[args[1]]
            if not doc then return end
            flush(id) -- the colors map through every edit after theirs
            local spans = {}
            for i = 4, #args - 1, 2 do
                table.insert(spans, { args[i], args[i + 1] })
            end
            doc:color(args[2], args[3], spans)
            -- Colors of an older edit: those of the later ones follow
            if not doc:up_to_date() then return end
            -- Colors nobody waits for (e.g. after a reload): the client asks again
            if tokens_ready(id) == 0 then dispatchers.server_request('workspace/semanticTokens/refresh', {}) end
        end

        local function process()
            while true do
                local message, rest, err = codec:decode(received)
                received = rest
                if err then
                    notify('window/showMessage', { type = MessageType.Warning, message = err })
                elseif type(message) == 'table' and message[1] == sym 'color' then
                    on_color(vim.list_slice(message, 2))
                elseif message then
                    -- A failing callback mustn't stop the messages after it
                    local ok, cb_err = xpcall(conversation.receive, debug.traceback, conversation, message)
                    if not ok then notify('window/showMessage', { type = MessageType.Error, message = cb_err }) end
                else
                    return
                end
            end
        end

        ---Storm's stderr, a whole line at a time
        local stderr = ''
        local function on_stderr(data)
            stderr = stderr .. data
            local lines = stderr:match('^(.*)\n')
            if not lines then return end
            stderr = stderr:sub(#lines + 2)
            notify('window/showMessage', { type = MessageType.Warning, message = lines })
        end

        -- The callbacks run in fast events: hand on from the main loop
        local proc = vim.system(argv, {
            stdin = true,
            stdout = function(_, data)
                if data then
                    vim.schedule(function()
                        received = received .. data
                        process()
                    end)
                end
            end,
            stderr = function(_, data)
                if data then vim.schedule(function() on_stderr(data) end) end
            end,
        }, function(result)
            vim.schedule(function()
                exited = true
                conversation:fail('Storm exited')
                dispatchers.on_exit(result.code, result.signal)
            end)
        end)

        local function write(message)
            if proc:is_closing() then return false end
            if M.trace then M.trace(message) end
            proc:write(codec:encode(message))
            return true
        end

        ---@param id integer
        local function flush_one(id)
            for _, e in ipairs(docs[id]:flush()) do
                write({ sym 'edit', id, e[1], e[2], e[3], e[4] })
            end
        end

        function flush(id)
            if id then
                if docs[id] then flush_one(id) end
                return
            end
            for doc_id in pairs(docs) do
                flush_one(doc_id)
            end
        end

        ---URIs with published compile errors
        ---@type table<string, true>
        local compile_errors = {}

        ---Publish the compile errors in `text`, replacing those of `scope`
        ---@param text string
        ---@param scope string[] file paths
        local function compiled(text, scope)
            local Errors = require('storm-mode.errors')
            local by_uri = {}
            for _, path in ipairs(scope) do
                by_uri[vim.uri_from_fname(vim.fn.fnamemodify(path, ':p'))] = {}
            end
            for _, item in ipairs(Errors.parse(text)) do
                local uri = vim.uri_from_fname(item.filename)
                local lines = Protocol.file_lines(item.filename) or {}
                by_uri[uri] = by_uri[uri] or {}
                table.insert(by_uri[uri], Errors.to_lsp(item, function(row) return lines[row + 1] or '' end))
            end
            for uri, diagnostics in pairs(by_uri) do
                if #diagnostics > 0 or compile_errors[uri] then
                    notify('textDocument/publishDiagnostics', { uri = uri, diagnostics = diagnostics })
                end
                compile_errors[uri] = #diagnostics > 0 or nil
            end
        end

        ---What the latest `run` of all functions printed, checked for errors once
        ---it pauses
        ---@type {text: string, scope: string[], generation: integer}?
        local running

        local next_progress = 0
        ---Begin a progress report ($/progress); returns the function that ends it
        ---@param message string
        ---@return fun()
        local function progress(message)
            next_progress = next_progress + 1
            local token = 'storm-mode.' .. next_progress
            dispatchers.server_request('window/workDoneProgress/create', { token = token })
            notify('$/progress', { token = token, value = { kind = 'begin', title = 'Storm', message = message } })
            return function() notify('$/progress', { token = token, value = { kind = 'end' } }) end
        end

        ---Reports of code running (storm/eval, storm/run); while there are any,
        ---busy isn't reported
        local running_reports = 0
        ---Counts changes of busy: a delayed report only if it stayed busy
        local busy_generation = 0
        ---@type fun()?
        local end_busy

        ---Storm has messages to answer for a while: report it, until it has none
        ---@param busy boolean
        local function on_busy(busy)
            busy_generation = busy_generation + 1
            if not busy then
                if end_busy then end_busy() end
                end_busy = nil
                return
            end
            local generation = busy_generation
            vim.defer_fn(function()
                if generation ~= busy_generation or running_reports > 0 or end_busy or exited then return end
                end_busy = progress('working')
            end, M.busy_ms)
        end

        conversation = require('storm-mode.conversation').new(write, function(item)
            if type(item) == 'string' then
                local run = running
                if not run then return report(item) end
                notify('storm/output', { text = item })
                run.text = run.text .. item
                run.generation = run.generation + 1
                local generation = run.generation
                vim.defer_fn(function()
                    if running == run and run.generation == generation then compiled(run.text, run.scope) end
                end, RUN_QUIET_MS)
            else
                notify(
                    'window/logMessage',
                    { type = MessageType.Warning, message = 'unhandled message: ' .. tostring(item[1]) }
                )
            end
        end, on_busy)

        ---Send a message after the changes it may refer to
        ---@param message storm-mode.sexp.list
        ---@param on_reply? storm-mode.conversation.callback waits for the reply
        local function send(message, on_reply)
            flush()
            if on_reply then return conversation:request(message, on_reply) end
            write(message)
        end

        local function fail(reply, err) reply({ code = -32803, message = tostring(err) }) end

        ---@class storm-mode.server.command_opts
        ---@field token? integer stream the text Storm prints to the client
        ---@field has_reply? boolean the reply ends the text (else a sentinel's)
        ---@field running? string code runs until the reply: reported as this

        ---Send a message and collect the text Storm prints
        ---@param reply fun(err?: table, result?: any) the request's, for a failure
        ---@param on_done fun(text: string, result: any[]?)
        ---@param opts? storm-mode.server.command_opts
        local function command(message, reply, on_done, opts)
            opts = opts or {}
            flush()
            local end_report = opts.running and progress(opts.running)
            if end_report then running_reports = running_reports + 1 end
            local token = opts.token
            conversation:capture(message, {
                reply = opts.has_reply,
                on_text = token and function(text) notify('storm/output', { text = text, token = token }) end,
                on_done = function(text, result, err)
                    if end_report then
                        end_report()
                        running_reports = running_reports - 1
                    end
                    if err then return fail(reply, err) end
                    on_done(text, result)
                end,
            })
        end

        ---The result of `repl-eval` or `run`: (result) or (nil error)
        local function outcome(text, result)
            local value, err = result and result[1], result and result[2]
            return {
                text = text,
                result = type(value) == 'string' and value or vim.NIL,
                error = type(err) == 'string' and err or vim.NIL,
            }
        end

        -- Swallow what Storm prints on starting ("Language server started.", include
        -- path warnings) into a log message of its own, not the first file's "Opened"
        conversation:capture(nil, { on_done = report })

        ---@class storm-mode.server.request
        ---@field cancelled boolean vim.lsp cancelled it

        ---Requests not answered yet, by id
        ---@type table<integer, storm-mode.server.request>
        local open_requests = {}
        local CANCELLED = {} -- raised by `ask` in a cancelled handler

        ---@alias storm-mode.server.handler fun(params: table, reply: fun(err?: table, result?: any), ask: storm-mode.names.ask)

        ---Run a request handler in a coroutine, with an `ask` that sends a message
        ---to Storm and waits for its reply. An error becomes the reply.
        ---@param handler storm-mode.server.handler
        ---@param request storm-mode.server.request
        local function run(handler, params, reply, request)
            local co
            local function resume(...)
                local ok, err = coroutine.resume(co, ...)
                if ok then return end
                if err == CANCELLED then return reply({ code = -32800, message = 'cancelled' }) end
                reply({ code = -32603, message = debug.traceback(co, tostring(err)) })
            end
            ---@type storm-mode.names.ask
            local function ask(message)
                -- A message sent can't be taken back, but a cancelled handler sends no more
                if request.cancelled then error(CANCELLED, 0) end
                send(message, resume)
                return coroutine.yield()
            end
            co = coroutine.create(function() handler(params, reply, ask) end)
            resume()
        end

        ---@return storm-mode.document? doc
        ---@return integer id
        local function document(params)
            local id = storm_id(params.textDocument.uri)
            return docs[id], id
        end

        ---@param doc storm-mode.document
        ---@param id integer
        ---@param pos lsp.Position
        ---@return string?
        local function name_at(doc, id, pos)
            local col, line = doc:column(pos)
            return require('storm-mode.complete').name_at(line, col, id)
        end

        ---@param uri string
        ---@param doc storm-mode.document
        local function open(uri, doc)
            local id = storm_id(uri)
            docs[id] = doc
            flush()
            local message = { sym 'open', id, vim.uri_to_fname(uri), doc.text, cursor_point(id, doc) }
            conversation:capture(message, {
                on_done = function(text)
                    report(text)
                    -- NOTE(workaround): Storm fails to open a file if a file in its package
                    -- doesn't parse, and never registers it: show why, and open it again
                    -- after a reload (see storm/reload)
                    local before = doc.failed
                    if not text:find('While processing (open', 1, true) then
                        doc.failed = nil
                        if before then compiled('', before) end
                        return
                    end
                    local errors = require('storm-mode.errors').parse(text)
                    doc.failed = vim.tbl_map(function(e) return e.filename end, errors)
                    compiled(text, before or {})
                    if before then return end
                    local first = errors[1]
                    local why = first
                            and string.format('%s:%d: %s', vim.fs.basename(first.filename), first.lnum, first.text)
                        or vim.trim(text:match('While processing %b():%s*([^\n]*)') or '')
                    notify('window/showMessage', {
                        type = MessageType.Error,
                        message = string.format(
                            "Storm couldn't open %s: %s\nFix it, then :Storm reload package",
                            vim.fs.basename(vim.uri_to_fname(uri)),
                            why
                        ),
                    })
                end,
            })
        end

        ---Documentation entries as plain text, as :Storm doc renders them
        ---@param found any[]
        ---@return string
        local function docs_text(found) return table.concat(require('storm-mode.doc').render(found).lines, '\n') end

        ---@type table<string, storm-mode.server.handler>
        local requests = {
            initialize = function(_, reply)
                reply(nil, {
                    serverInfo = { name = 'storm', version = M.VERSION },
                    capabilities = {
                        positionEncoding = 'utf-32',
                        -- Full: vim.lsp's incremental changes are wrong in Neovim 0.12 (J over a
                        -- buffer of empty lines); Document:change diffs, so Storm gets only edits
                        textDocumentSync = { openClose = true, change = 1 },
                        semanticTokensProvider = {
                            legend = { tokenTypes = Document.TOKEN_TYPES, tokenModifiers = {} },
                            full = true,
                        },
                        completionProvider = {
                            triggerCharacters = vim.split(
                                'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ_.:',
                                ''
                            ),
                            resolveProvider = true,
                        },
                        hoverProvider = true,
                        signatureHelpProvider = { triggerCharacters = { '(', ',' } },
                        definitionProvider = true,
                        codeActionProvider = true,
                        -- Pulled after every change
                        diagnosticProvider = { interFileDependencies = false, workspaceDiagnostics = false },
                    },
                })
            end,
            -- Storm exits on `quit`; vim.lsp terminates it if it takes too long
            shutdown = function(_, reply)
                closing = true
                send({ sym 'quit' })
                reply(nil, vim.NIL)
            end,
            ['textDocument/semanticTokens/full'] = function(params, reply)
                local doc, id = document(params)
                -- Closed meanwhile: no result (vim.lsp expects nil, not null)
                if not doc then return reply(nil, nil) end
                local done = false
                local function answer()
                    if done then return end
                    done = true
                    -- The document now: opened again meanwhile (storm/reload), it's a new one
                    reply(nil, { data = (docs[id] or doc):tokens() })
                end
                if doc:up_to_date() then return answer() end
                waiting[id] = waiting[id] or {}
                table.insert(waiting[id], answer)
                vim.defer_fn(function()
                    if done then return end
                    -- No longer waiting: the colors, when they come, ask for a refresh
                    waiting[id] = vim.tbl_filter(function(w) return w ~= answer end, waiting[id] or {})
                    answer()
                end, M.color_wait_ms)
            end,
            -- In the server's copy of the text, as Storm has it: during an
            -- operator (e.g. `=`), Neovim reports the changes only at the end
            ['storm/indent'] = function(params, reply)
                local doc, id = document(params)
                if not doc then return reply(nil, vim.NIL) end
                local text = doc:line(params.line)
                local first = text:find('[^ \t]')
                local col = vim.str_utfindex(text, 'utf-32', first and first - 1 or #text, false)
                local offset = doc:offset({ line = params.line, character = col })
                send({ sym 'indent', id, offset }, function(args)
                    if not args or args[1] ~= id then return reply(nil, vim.NIL) end
                    local kind, value = tostring(args[2]), args[3]
                    if kind == 'level' then
                        reply(nil, { level = M.indent_level(value) })
                    elseif kind == 'as' then
                        reply(nil, doc:position(value))
                    else
                        reply(nil, vim.NIL)
                    end
                end)
            end,
            ['textDocument/completion'] = function(params, reply, ask)
                local doc, id = document(params)
                if not doc then return reply(nil, nil) end
                local pos = params.position
                local col, line = doc:column(pos)
                local Complete = require('storm-mode.complete')
                local start = Complete.word_start(line, col, id)
                local base = line:sub(start + 1, col)
                local range = {
                    start = { line = pos.line, character = vim.str_utfindex(line, 'utf-32', start, false) },
                    ['end'] = pos,
                }
                local items = {}
                for _, choice in
                    ipairs(
                        Complete.choices(
                            require('storm-mode.names').complete(base, require('storm-mode.names').scope(id), ask)
                        )
                    )
                do
                    table.insert(items, Complete.item(choice, range, params.textDocument.uri))
                end
                reply(nil, { isIncomplete = false, items = items })
            end,
            -- The documentation of the highlighted item's first overload: one lookup,
            -- not one per overload (a template like Array lists every instance)
            ['completionItem/resolve'] = function(item, reply, ask)
                local data = item.data or {}
                local signatures = data.signatures or {}
                local text = table.concat(signatures, '\n')
                if data.uri and signatures[1] then
                    local doc, id = document({ textDocument = { uri = data.uri } })
                    local Names = require('storm-mode.names')
                    local found = doc and Names.docs(signatures[1], Names.scope(id), ask, true) or {}
                    if #found > 0 then text = docs_text(found) .. (#signatures > 1 and '\n\n' .. text or '') end
                end
                item.documentation = { kind = 'plaintext', value = text }
                reply(nil, item)
            end,
            ['textDocument/hover'] = function(params, reply, ask)
                local doc, id = document(params)
                local name = doc and name_at(doc, id, params.position)
                if not name then return reply(nil, nil) end
                local found = require('storm-mode.names').lookup(name, id, ask)
                if #found == 0 then return reply(nil, nil) end
                reply(nil, { contents = { kind = 'plaintext', value = docs_text(found) } })
            end,
            ['textDocument/signatureHelp'] = function(params, reply, ask)
                local doc, id = document(params)
                if not doc then return reply(nil, nil) end
                local pos, lines = params.position, {}
                for row = math.max(pos.line - SIGNATURE_LINES, 0), pos.line - 1 do
                    table.insert(lines, doc:line(row))
                end
                local col, last = doc:column(pos)
                table.insert(lines, last:sub(1, col))
                local Names = require('storm-mode.names')
                local help = require('storm-mode.signature').help(
                    table.concat(lines, '\n'),
                    function(name) return Names.lookup(name, id, ask) end
                )
                reply(nil, help)
            end,
            ['textDocument/definition'] = function(params, reply, ask)
                local doc, id = document(params)
                local name = doc and name_at(doc, id, params.position)
                if not name then return reply(nil, nil) end
                local locations, cpp = require('storm-mode.definition').locations(name, id, ask)
                if #locations == 0 and #cpp > 0 then
                    notify('window/showMessage', {
                        type = MessageType.Info,
                        message = string.format("%s is defined in Storm's C++ source (%s)", name, cpp[1]),
                    })
                end
                reply(nil, locations)
            end,
            ['textDocument/diagnostic'] = function(params, reply)
                local doc, id = document(params)
                if not doc then return reply(nil, { kind = 'full', items = {} }) end
                local Errors = require('storm-mode.errors')
                -- Neovim asks right after each change: after the round's changes,
                -- sent as one edit (see didChange)
                vim.schedule(function()
                    if exited then return end
                    flush(id)
                    conversation:capture({ sym 'error', id }, {
                        on_done = function(text, _, err)
                            if err then return reply({ code = -32803, message = err }) end
                            local items = {}
                            for _, item in ipairs(Errors.parse(text)) do
                                table.insert(items, Errors.to_lsp(item, function(row) return doc:line(row) end))
                            end
                            reply(nil, { kind = 'full', items = items })
                        end,
                    })
                end)
            end,
            ['storm/complete'] = function(params, reply, ask)
                reply(nil, require('storm-mode.names').complete(params.query, params.scope, ask))
            end,
            ['storm/docs'] = function(params, reply, ask)
                local found, err = require('storm-mode.names').docs(params.name, params.scope, ask)
                if not found then return fail(reply, err) end
                reply(nil, found)
            end,
            ['storm/eval'] = function(params, reply)
                local doc = params.textDocument and document(params)
                local file = doc and vim.uri_to_fname(params.textDocument.uri) or vim.NIL
                local expr = vim.trim(params.expr):gsub('%s+', ' ')
                local shown = vim.fn.strchars(expr) > 40 and vim.fn.strcharpart(expr, 0, 39) .. '…' or expr
                command(
                    { sym 'repl-eval', REPL, params.expr, file },
                    reply,
                    function(text, result) reply(nil, outcome(text, result)) end,
                    { token = params.token, has_reply = true, running = 'evaluating ' .. shown }
                )
            end,
            ['storm/run'] = function(params, reply)
                local doc, id = document(params)
                if not doc then return fail(reply, 'not open in Storm') end
                local scope = { vim.uri_to_fname(params.textDocument.uri) }
                if not params.position then
                    running = { text = '', scope = scope, generation = 0 }
                    send({ sym 'run', id })
                    return reply(nil, {})
                end
                local message = { sym 'run', id, (doc:offset(params.position)) }
                local at = string.format('%s:%d', vim.fs.basename(scope[1]), params.position.line + 1)
                command(message, reply, function(text, result)
                    compiled(text, scope)
                    reply(nil, outcome(text, result))
                end, {
                    token = params.token,
                    has_reply = true,
                    running = 'running the function at ' .. at,
                })
            end,
            ['storm/reload'] = function(params, reply)
                -- Open documents with their text, other files from disk
                local targets = vim.tbl_map(function(path)
                    for id in pairs(docs) do
                        if vim.api.nvim_buf_get_name(id) == path then return id end
                    end
                    return path
                end, params.files)
                command({ sym 'reload', unpack(targets) }, reply, function(text)
                    compiled(text, params.scope)
                    for id, doc in pairs(docs) do
                        if doc.failed then
                            local again = Document.new(doc.text)
                            again.failed = doc.failed
                            open(vim.uri_from_bufnr(id), again)
                        end
                    end
                    -- Syntax errors are pulled after edits; a new grammar changes them too
                    dispatchers.server_request('workspace/diagnostic/refresh', {})
                    reply(nil, { text = text })
                end)
            end,
            -- :Storm commands as code actions, run by the client's `storm` command
            -- (lsp/storm.lua)
            ['textDocument/codeAction'] = function(params, reply)
                if not document(params) then return reply(nil, {}) end
                local actions = {}
                local function action(title, args, range)
                    local command = { title = title, command = 'storm', arguments = { { args = args, range = range } } }
                    table.insert(actions, { title = title, command = command })
                end
                if vim.endswith(params.textDocument.uri, '.bs') then
                    local from, to = params.range.start, params.range['end']
                    if from.line ~= to.line or from.character ~= to.character then
                        -- A selection ending at a line's start ends on the line before
                        local last = (to.character == 0 and to.line > from.line) and to.line or to.line + 1
                        action('Evaluate the selection', { 'eval' }, { from.line + 1, last })
                    end
                    action('Run the function at the cursor', { 'run', 'cursor' })
                    action("Run the file's functions", { 'run' })
                end
                action('Reload the file', { 'reload' })
                reply(nil, actions)
            end,
            ['storm/repls'] = function(_, reply, ask)
                local names = ask({ sym 'repl-available' }) or {}
                reply(nil, vim.tbl_filter(function(name) return type(name) == 'string' end, names))
            end,
            ['storm/debug'] = function(params, reply)
                local doc, id = document(params)
                if not doc then return fail(reply, 'not open in Storm') end
                local message = ({
                    tree = { sym 'debug', id, sym 't' },
                    content = { sym 'debug', id, vim.NIL },
                    error = { sym 'error', id },
                })[params.kind]
                command(message, reply, function(text) reply(nil, { text = text }) end)
            end,
        }

        ---@type table<string, fun(params: table)>
        local notifications = {
            ['$/cancelRequest'] = function(params)
                local request = open_requests[params.id]
                if request then request.cancelled = true end
            end,
            ['storm/point'] = function(params)
                local doc, id = document(params)
                if doc then send({ sym 'point', id, (doc:offset(params.position)) }) end
            end,
            ['textDocument/didOpen'] = function(params)
                open(params.textDocument.uri, Document.new(params.textDocument.text))
            end,
            ['textDocument/didChange'] = function(params)
                local doc, id = document(params)
                if not doc then return end
                -- One edit for all changes in this event-loop round (see Document:flush)
                if not doc:has_changes() then vim.schedule(function() flush(id) end) end
                for _, change in ipairs(params.contentChanges) do
                    doc:change(change.text)
                end
            end,
            ['textDocument/didClose'] = function(params)
                local doc, id = document(params)
                if not doc then return end
                docs[id] = nil
                tokens_ready(id)
                send({ sym 'close', id })
            end,
        }

        ---@type storm-mode.server
        local srv = {
            pid = proc.pid,
            request = function(method, params, callback)
                if exited then return false end
                next_id = next_id + 1
                local id, handler = next_id, requests[method]
                -- Answer later: the client records the request after this returns.
                -- But send to Storm now, in order with notifications.
                local function reply(err, result)
                    open_requests[id] = nil
                    -- vim.lsp's RPC client drops these (rpc.lua): they aren't errors to show
                    if err and err.code == -32800 then return end
                    -- Storm exited: replies go out at once, the client is about to go
                    if exited then return callback(err, result, id) end
                    vim.schedule(function() callback(err, result, id) end)
                end
                if handler then
                    local request = { cancelled = false }
                    open_requests[id] = request
                    run(handler, params, reply, request)
                else
                    reply({ code = -32601, message = 'storm-mode: unknown method ' .. method })
                end
                return true, id
            end,
            notify = function(method, params)
                if proc:is_closing() then return false end
                local handler = notifications[method]
                if handler then handler(params) end
                return true
            end,
            is_closing = function() return closing or exited end,
            terminate = function()
                closing = true
                if not proc:is_closing() then proc:kill('sigterm') end
            end,
        }
        return srv
    end
end

return M
