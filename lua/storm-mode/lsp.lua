-- The Storm process: starting and stopping it, sending messages, matching
-- replies to requests, and collecting the text it prints
local M = {}

local Config = require('storm-mode.config')
local Output = require('storm-mode.output')
local Protocol = require('storm-mode.protocol')
local sym = Protocol.sym

M.process_buffer = ''

---vim.NIL is userdata
---@diagnostic disable-next-line: duplicate-doc-alias
---@alias vim.NIL userdata

---@alias storm-mode.lsp.message storm-mode.sexp.list

M.lsp_handle = nil ---@type vim.SystemObj?

---Milliseconds to wait for Storm to quit before killing it
local QUIT_TIMEOUT_MS = 2000

---A Storm process; its callbacks do nothing once a newer one has started
---@class storm-mode.lsp.proc
---@field obj vim.SystemObj
---@field stopping boolean asked to quit: don't warn when it exits
---@field restart boolean start a new process when it has exited

---@type storm-mode.lsp.proc?
local current

---@type fun()[]
local start_hooks = {}

---Whether Storm is running
---@return boolean
function M.is_running() return current ~= nil and not current.obj:is_closing() end

---Run `hook` whenever a new Storm process has started
---@param hook fun()
function M.on_start(hook) table.insert(start_hooks, hook) end

---Start Storm if it is not running
function M.start()
    if not M.is_running() then M.start_compiler() end
end

------------------------------------------------------------------------------
-- Replies

---@alias storm-mode.lsp.callback fun(reply: storm-mode.sexp[]?, err: string?)

---Callbacks waiting for a reply, per header. There are no request ids, but
---Storm answers in order.
---@type table<string, storm-mode.lsp.callback[]>
M.pending = {}

---Wait for the next message with `header`
---@param header string
---@param callback storm-mode.lsp.callback called with the message minus its header
local function expect(header, callback)
    M.pending[header] = M.pending[header] or {}
    table.insert(M.pending[header], callback)
end

---Fail all pending requests, e.g. because Storm exited
---@param reason string
function M.fail_pending(reason)
    local pending = M.pending
    M.pending = {}
    for _, queue in pairs(pending) do
        for _, callback in ipairs(queue) do
            local ok, err = pcall(callback, nil, reason)
            if not ok then Output.notify('error in request callback: ' .. tostring(err), vim.log.levels.ERROR) end
        end
    end
end

---Pass a message to the request waiting for it; `color` messages come unasked
---@param message storm-mode.sexp[]
function M.resolve(message)
    local header = tostring(message[1])
    local args = vim.list_slice(message, 2)

    local queue = M.pending[header]
    if queue ~= nil and #queue > 0 then
        table.remove(queue, 1)(args)
    elseif header == 'color' then
        local sbufnr = args[1] --[[@as integer]]
        local edit_id = args[2] --[[@as integer]]
        local start = args[3] --[[@as integer]]
        local colors = {} ---@type [integer, storm-mode.sym|vim.NIL][]
        for i = 4, #args - 1, 2 do
            table.insert(colors, { args[i], args[i + 1] })
        end
        require('storm-mode.buffer').apply_colors(sbufnr, colors, edit_id, start)
    else
        Output.notify('unhandled message: ' .. header, vim.log.levels.WARN)
    end
end

------------------------------------------------------------------------------
-- Output capture
--
-- The text Storm prints isn't tagged with the command it belongs to. Storm
-- handles one message at a time, so a command's text arrives before the reply
-- to the next message: it ends with the reply to a request sent right after it.
--
-- Code that Storm runs is the exception: for `run` and `repl-eval`, Storm
-- starts the code in a thread of its own and goes on with the next message, so
-- the code's text can arrive while later commands collect theirs (see :help
-- storm-mode.limitations).

---@class storm-mode.lsp.capture_opts
---@field on_text? fun(chunk: string) called with output as it arrives
---@field on_done? fun(text: string, reply: storm-mode.sexp[]?, err: string?) called with all output when the command is done
---@field reply? boolean the command has a reply (e.g. repl-eval), which marks the end of its output

---@class storm-mode.lsp.capture
---@field opts storm-mode.lsp.capture_opts
---@field chunks string[]

---Captures waiting for their end, oldest first. Output goes to the oldest.
---@type storm-mode.lsp.capture[]
local captures = {}

---Where output that belongs to no capture goes, e.g. from `(run file)`
---@type fun(chunk: string)?
local stream

---Send output that belongs to no capture to `on_text`; nil to notify it
---@param on_text fun(chunk: string)?
function M.set_output_stream(on_text) stream = on_text end

---Milliseconds to collect output that belongs to no command before showing it
local UNATTRIBUTED_DELAY_MS = 50
local unattributed = ''
local unattributed_scheduled = false

---Notify output that belongs to no command, in batches
---@param text string
local function on_unattributed(text)
    unattributed = unattributed .. text
    if unattributed_scheduled then return end
    unattributed_scheduled = true
    vim.defer_fn(function()
        unattributed_scheduled = false
        local pending = unattributed
        unattributed = ''
        Output.notify(pending, Output.level_of(pending))
    end, UNATTRIBUTED_DELAY_MS)
end

---@param text string
local function on_text(text)
    local capture = captures[1]
    if capture == nil then
        if stream then
            stream(text)
        else
            on_unattributed(text)
        end
        return
    end
    table.insert(capture.chunks, text)
    if capture.opts.on_text then capture.opts.on_text(text) end
end

---@param capture storm-mode.lsp.capture
---@param reply storm-mode.sexp[]?
---@param err string?
local function finish(capture, reply, err)
    -- Captures end in order, except when Storm exits and all fail at once
    for i, c in ipairs(captures) do
        if c == capture then
            table.remove(captures, i)
            break
        end
    end
    if capture.opts.on_done then capture.opts.on_done(table.concat(capture.chunks), reply, err) end
end

---Send `message` and collect what Storm prints while handling it
---@param message storm-mode.lsp.message?
---@param opts? storm-mode.lsp.capture_opts
function M.capture(message, opts)
    -- Start first: a new process captures its own startup output
    M.start()
    local capture = { opts = opts or {}, chunks = {} }
    table.insert(captures, capture)
    if capture.opts.reply and message then
        expect(tostring(message[1]), function(reply, err) finish(capture, reply, err) end)
        M.send(message)
    else
        if message then M.send(message) end
        expect('supported', function(_, err) finish(capture, nil, err) end)
        M.send({ sym 'supported', 'bs' })
    end
end

---M.capture, showing the output as a notification (start, open, quit)
---@param message storm-mode.lsp.message?
function M.capture_notify(message)
    M.capture(message, {
        on_done = Output.notify_lines,
    })
end

---Decode and handle all complete messages received so far
function M.process_messages()
    while true do
        local message, rest, err = Protocol.dec_message(M.process_buffer)
        M.process_buffer = rest
        if err ~= nil then
            Output.notify(err, vim.log.levels.WARN)
        elseif type(message) == 'string' then
            on_text(message)
        elseif type(message) == 'table' then
            local ok, handler_err = xpcall(M.resolve, debug.traceback, message)
            if not ok then
                Output.notify(
                    'error handling ' .. tostring(message[1]) .. ':\n' .. tostring(handler_err),
                    vim.log.levels.ERROR
                )
            end
        else
            return
        end
    end
end

---@param err? string
---@param data? string
function M._on_stdout(err, data)
    assert(not err, err)
    if data then
        M.process_buffer = M.process_buffer .. data
        vim.schedule(M.process_messages)
    end
end

---Run the `User` autocommands StormStarted and StormStopped
---@param pattern string
---@param data table
local function fire(pattern, data)
    local ok, err = pcall(vim.api.nvim_exec_autocmds, 'User', { pattern = pattern, modeline = false, data = data })
    if not ok then
        Output.notify('error in User ' .. pattern .. ' autocommand: ' .. tostring(err), vim.log.levels.ERROR)
    end
end

---Called (in a fast event) when a Storm process has exited
---@param code integer
---@param signal integer
---@param proc storm-mode.lsp.proc
function M._on_exit(code, signal, proc)
    vim.schedule(function()
        if current ~= proc then
            return -- an older process
        end

        current = nil
        M.lsp_handle = nil
        M.fail_pending('Storm exited')
        if not proc.stopping then
            Output.notify(
                string.format('exited unexpectedly (code %d, signal %d); it starts again when needed', code, signal),
                vim.log.levels.WARN
            )
        end
        fire('StormStopped', { code = code, signal = signal, expected = proc.stopping })
        if proc.restart then M.start() end
    end)
end

---Command line arguments for Storm
---@return string[]
function M.compiler_args()
    local args = { '-r', Config.root }
    for _, inc in ipairs(Config.include) do
        vim.list_extend(args, { '-I', inc.package, vim.fn.fnamemodify(inc.path, ':p') })
    end
    table.insert(args, '--server')
    return args
end

---Start Storm in the background
function M.start_compiler()
    if vim.uv.fs_stat(Config.compiler) == nil then error('`storm` binary not found: ' .. Config.compiler) end
    -- The callbacks run from the event loop, once proc is set below
    local proc ---@type storm-mode.lsp.proc
    -- Stream stderr as logger warnings
    local errors = Output.stream(function(block) Output.notify_lines(block, vim.log.levels.WARN) end)
    local ok, obj = pcall(vim.system, { Config.compiler, unpack(M.compiler_args()) }, {
        stdin = true,
        stdout = function(err, data)
            if current == proc then M._on_stdout(err, data) end
        end,
        -- Some of Storm's warnings (e.g. about include paths) go to stderr
        stderr = function(_, data)
            if data and current == proc then errors:push(data) end
        end,
    }, function(result)
        -- A fast event: flushing notifies right away
        vim.schedule(function() errors:flush() end)
        M._on_exit(result.code, result.signal, proc)
    end)
    if not ok then error('failed to start Storm: ' .. tostring(obj)) end
    proc = { obj = obj, stopping = false, restart = false }

    -- A new process knows nothing about earlier symbols or requests
    current = proc
    M.lsp_handle = obj
    M.process_buffer = ''
    Protocol.reset()
    stream = nil
    M.fail_pending('Storm restarted')

    M.capture_notify(nil)
    for _, hook in ipairs(start_hooks) do
        hook()
    end
    fire('StormStarted', {})
end

---Ask Storm to quit, killing it if it does not exit in time
function M.stop()
    if not M.is_running() then return end
    local proc = current --[[@as storm-mode.lsp.proc]]
    proc.stopping = true
    -- Storm exits without answering, which ends the capture
    M.capture_notify({ sym 'quit' })
    vim.defer_fn(function()
        if not proc.obj:is_closing() then proc.obj:kill('sigterm') end
    end, QUIT_TIMEOUT_MS)
end

---Restart Storm; open buffers are re-opened by the start hooks
function M.restart()
    if M.is_running() then
        current.restart = true
        M.stop()
    else
        M.start()
    end
end

---Send a message, starting Storm if needed
---@param message storm-mode.lsp.message
function M.send(message)
    if not M.is_running() then M.start() end
    (current --[[@as storm-mode.lsp.proc]]).obj:write(Protocol.enc_message(message))
end

---Send a request; `callback` gets the reply without its header, or nil and an
---error message if Storm exits first
---@param message storm-mode.lsp.message
---@param callback storm-mode.lsp.callback
function M.request(message, callback)
    -- Start first: starting resets the pending requests
    M.start()
    expect(tostring(message[1]), callback)
    M.send(message)
end

---Send a request and wait for the reply; a late reply is dropped
---@param message storm-mode.lsp.message
---@param timeout_ms integer
---@return storm-mode.sexp[]? reply
---@return string? err
function M.request_sync(message, timeout_ms)
    local done, reply, err = false, nil, nil
    M.request(message, function(r, e)
        done, reply, err = true, r, e
    end)
    vim.wait(timeout_ms, function() return done end, 5)
    if not done then return nil, 'timeout' end
    return reply, err
end

return M
