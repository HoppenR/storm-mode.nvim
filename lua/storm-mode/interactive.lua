-- :Storm eval, run and reload (storm/eval, storm/run, storm/reload in server.lua)
local M = {}

local Lsp = require('storm-mode.lsp')
local Output = require('storm-mode.output')

local TIMEOUT_MS = 5000
---Milliseconds without output from `:Storm run` after which it's shown
local RUN_QUIET_MS = 300

---The REPL's name, for the prompt (the server uses Basic Storm's)
M.REPL = 'bs'

---File name of a buffer, or nil for buffers without a file
---@param bufnr integer
---@return string?
local function file_name(bufnr)
    local name = vim.api.nvim_buf_get_name(bufnr)
    if name == '' or name:match('^%a[%w+.-]*://') then return nil end
    return name
end

---The buffer's document, if it's attached to Storm
---@param bufnr integer
---@return lsp.TextDocumentIdentifier?
local function text_document(bufnr)
    if require('storm-mode.buffer').storm_id(bufnr) then return { uri = vim.uri_from_bufnr(bufnr) } end
end

---REPLs Storm offers
---@return string[]
function M.repls() return Lsp.request_sync(nil, 'storm/repls', {}, TIMEOUT_MS) or {} end

---`:Storm repl list`
function M.list_repls()
    local names = vim.tbl_map(function(name) return ("'%s'"):format(name) end, M.repls())
    Output.notify('REPLs: ' .. (#names > 0 and table.concat(names, ', ') or 'none'))
end

---@class storm-mode.interactive.evaluate_opts
---@field bufnr? integer buffer whose package names are looked up in
---@field on_output fun(chunk: string) output printed while evaluating
---@field on_done fun(result: string?, err: string?) the result, or an error

---Evaluate `expr` in Storm's REPL
---@param expr string
---@param opts storm-mode.interactive.evaluate_opts
function M.evaluate(expr, opts)
    local bufnr = opts.bufnr or vim.api.nvim_get_current_buf()
    Lsp.request(bufnr, 'storm/eval', { expr = expr, textDocument = text_document(bufnr) }, function(r, err)
        if not r then return opts.on_done(nil, 'eval failed: ' .. tostring(err)) end
        if r.result ~= vim.NIL then return opts.on_done(r.result) end
        opts.on_done(nil, r.error ~= vim.NIL and r.error or 'eval failed')
    end, opts.on_output)
end

---`:Storm eval`: evaluate an expression (prompts if `expr` is empty)
---@param expr? string
function M.eval(expr)
    if expr == nil or expr == '' then
        vim.ui.input({ prompt = M.REPL .. '> ' }, function(input)
            if input and input ~= '' then M.eval(input) end
        end)
        return
    end

    local Repl = require('storm-mode.repl')
    local in_repl, shown = Repl.exists(), Repl.visible()
    if in_repl then Repl.add_input(expr) end
    local lines = Output.stream(Output.echo)
    M.evaluate(expr, {
        bufnr = vim.api.nvim_get_current_buf(),
        on_output = function(chunk)
            if in_repl then Repl.add_output(chunk) end
            if not shown then lines:push(chunk) end
        end,
        on_done = function(result, err)
            lines:flush()
            if in_repl then Repl.add_result(result, err) end
            if shown then return end
            if result then
                Output.echo('=> ' .. result)
            else
                Output.notify(err or 'eval failed', vim.log.levels.ERROR)
            end
        end,
    })
end

---Run all public functions without parameters in the current file, or the one
---at the cursor. Running all gets no reply: its output belongs to no command.
---@param at_cursor boolean
function M.run(at_cursor)
    local bufnr = vim.api.nvim_get_current_buf()
    local params = { textDocument = text_document(bufnr) }
    if not params.textDocument then return end
    local lines = Output.stream(Output.echo)

    if at_cursor then
        params.position = vim.lsp.util.make_position_params(0, 'utf-32').position
        Lsp.request(bufnr, 'storm/run', params, function(r)
            lines:flush()
            if not r then return end
            if r.result ~= vim.NIL then
                Output.echo('=> ' .. r.result)
            elseif r.error ~= vim.NIL then
                Output.notify(r.error, vim.log.levels.ERROR)
            end
        end, function(chunk) lines:push(chunk) end)
        return
    end

    local generation = 0
    Lsp.set_output_stream(function(chunk)
        lines:push(chunk)
        -- The rest of a line, once the output pauses
        generation = generation + 1
        local current = generation
        vim.defer_fn(function()
            if current == generation then lines:flush() end
        end, RUN_QUIET_MS)
    end)
    Lsp.request(bufnr, 'storm/run', params, function() end)
end

---Write modified buffers (with a file) matching `pred`
---@param pred fun(bufnr: integer): boolean
function M.write_buffers(pred)
    for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
        if
            vim.api.nvim_buf_is_loaded(bufnr)
            and vim.bo[bufnr].modified
            and vim.bo[bufnr].buftype == ''
            and file_name(bufnr)
            and pred(bufnr)
        then
            vim.api.nvim_buf_call(bufnr, function() vim.cmd('silent update') end)
        end
    end
end

---Reload in Storm and show the outcome
---@param files string[] files or directories (ending in /); open ones with their text
---@param scope string[] files whose compile errors are replaced
local function reload(files, scope)
    Lsp.request(nil, 'storm/reload', { files = files, scope = scope }, function(r)
        if r then Output.notify(r.text, r.text:find('error') and vim.log.levels.WARN or vim.log.levels.INFO) end
    end)
end

---Reload the current buffer in Storm, with its current content
function M.reload_buffer()
    local bufnr = vim.api.nvim_get_current_buf()
    local name = text_document(bufnr) and file_name(bufnr)
    if name then reload({ name }, { name }) end
end

---Reload the package of the current buffer from disk, writing modified buffers
function M.reload_package()
    local name = file_name(vim.api.nvim_get_current_buf())
    if name == nil then
        Output.notify('the buffer has no file', vim.log.levels.ERROR)
        return
    end
    local dir = vim.fn.fnamemodify(name, ':p:h')
    M.write_buffers(function(b) return vim.fn.fnamemodify(vim.api.nvim_buf_get_name(b), ':p:h') == dir end)
    local files = vim.tbl_filter(
        function(path) return vim.fn.isdirectory(path) == 0 end,
        vim.fn.glob(dir .. '/*', false, true)
    )
    reload({ dir .. '/' }, files)
end

---Reload files: Storm buffers with their content, others from disk
---@param files string[] file names (expanded like |expand()|, e.g. `%`)
function M.reload_files(files)
    local paths = {}
    for _, file in ipairs(files) do
        local path = vim.fn.fnamemodify(vim.fn.expand(file), ':p')
        local bufnr = vim.fn.bufnr(path)
        if bufnr ~= -1 and not text_document(bufnr) then M.write_buffers(function(b) return b == bufnr end) end
        table.insert(paths, path)
    end
    reload(paths, paths)
end

return M
