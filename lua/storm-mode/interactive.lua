---Evaluating, running and reloading code in the running Storm process
local M = {}

local Errors = require('storm-mode.errors')
local Lsp = require('storm-mode.lsp')
local Output = require('storm-mode.output')
local sym = require('storm-mode.protocol').sym

local REPL_TIMEOUT_MS = 5000

---The REPL that is used: Basic Storm's. Storm keeps one per language for the
---whole process, shared by all evaluations (:Storm eval and the REPL buffer).
M.REPL = 'bs'

---File name of a buffer, or nil for buffers without a file
---@param bufnr integer
---@return string?
local function file_name(bufnr)
    local name = vim.api.nvim_buf_get_name(bufnr)
    if name == '' or name:match('^%a[%w+.-]*://') then return nil end
    return name
end

---REPLs the running Storm process offers: one per language package with a REPL
---@return string[]
function M.repls()
    local reply = Lsp.request_sync({ sym 'repl-available' }, REPL_TIMEOUT_MS)
    return vim.tbl_filter(function(r) return type(r) == 'string' end, reply or {})
end

---`:Storm repl list`: show the REPLs of the running Storm (storm-mode uses M.REPL)
function M.list_repls()
    if not Lsp.is_running() then
        Output.notify('not running, see :Storm start', vim.log.levels.WARN)
        return
    end
    local names = vim.tbl_map(function(name) return ("'%s'"):format(name) end, M.repls())
    Output.notify('REPLs: ' .. (#names > 0 and table.concat(names, ', ') or 'none'))
end

---Show the result of `repl-eval` (or `run`): (result) or (nil error)
---@param args storm-mode.sexp[]
local function on_result(args)
    local result, err = args[1], args[2]
    if type(result) == 'string' then
        Output.echo('=> ' .. result)
    elseif type(err) == 'string' then
        Output.notify(err, vim.log.levels.ERROR)
    end
end

---@class storm-mode.interactive.evaluate_opts
---@field bufnr? integer storm-mode buffer whose package names are looked up in
---@field on_output fun(chunk: string) output printed while evaluating
---@field on_done fun(result: string?, err: string?) the result, or an error

---Evaluate `expr` in Storm's REPL
---@param expr string
---@param opts storm-mode.interactive.evaluate_opts
function M.evaluate(expr, opts)
    local file
    if opts.bufnr and require('storm-mode.buffer').storm_id(opts.bufnr) then -- sends pending changes
        file = file_name(opts.bufnr)
    end
    Lsp.capture({ sym 'repl-eval', M.REPL, expr, file or vim.NIL }, {
        reply = true,
        on_text = opts.on_output,
        on_done = function(_, reply, err)
            if reply == nil then
                opts.on_done(nil, 'eval failed: ' .. tostring(err))
                return
            end
            local result, eval_err = reply[1], reply[2]
            if type(result) == 'string' then
                opts.on_done(result)
            else
                opts.on_done(nil, type(eval_err) == 'string' and eval_err or 'eval failed')
            end
        end,
    })
end

---`:Storm eval`: evaluate an expression (prompts if `expr` is empty). It's added
---to the REPL buffer if there is one, and echoed unless that buffer is shown.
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

---Storm's id for the current buffer, with all changes sent
---@return integer?
local function current_file() return require('storm-mode.buffer').storm_id(vim.api.nvim_get_current_buf()) end

---Milliseconds without output after which run output is checked for errors
local RUN_QUIET_MS = 300

---Run all public functions without parameters in the current file, or the one
---closest to the cursor. Running one function is answered with its result,
---which marks the end of its output. Running all happens asynchronously in
---Storm without a reply, so output that belongs to no other command is treated
---as output of the run, until the next run.
---@param at_cursor boolean
function M.run(at_cursor)
    local file = current_file()
    if file == nil then return end
    local message = { sym 'run', file }
    if at_cursor then
        table.insert(message, require('storm-mode.buffer').cursor_char(vim.api.nvim_get_current_buf()))
    end
    local scope = { vim.api.nvim_get_current_buf() }
    local lines = Output.stream(Output.echo)

    if at_cursor then
        Lsp.capture(message, {
            reply = true,
            on_text = function(chunk) lines:push(chunk) end,
            on_done = function(text, reply, err)
                lines:flush()
                if err then return end
                if reply then on_result(reply) end
                Errors.from_compile_output(text, scope)
            end,
        })
        return
    end

    -- Start first: starting Storm resets the output stream
    Lsp.start()
    local output = ''
    local generation = 0
    Lsp.set_output_stream(function(chunk)
        lines:push(chunk)
        output = output .. chunk
        -- Check for errors once the output pauses
        generation = generation + 1
        local current = generation
        vim.defer_fn(function()
            if current ~= generation then return end
            lines:flush()
            Errors.from_compile_output(output, scope)
        end, RUN_QUIET_MS)
    end)
    Lsp.send(message)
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

---Send a reload request and show its outcome
---@param targets (integer|string)[] file ids, files or directories
---@param scope (integer|string)[] files whose compile errors are replaced
local function reload(targets, scope)
    Lsp.capture({ sym 'reload', unpack(targets) }, {
        on_done = function(text, _, err)
            if err then return end
            Output.notify(text, Output.level_of(text))
            Errors.from_compile_output(text, scope)
        end,
    })
end

---Reload the current (storm-mode) buffer in Storm, with its current content
function M.reload_buffer()
    local file = current_file()
    if file == nil then return end
    reload({ file }, { vim.api.nvim_get_current_buf() })
end

---Reload the package (directory) of the current buffer; Storm reads it from
---disk, so modified buffers in it are written first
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

---Reload files: storm-mode buffers with their content, others from disk (written
---first if modified)
---@param files string[] file names (expanded like |expand()|, e.g. `%`)
function M.reload_files(files)
    local Buffer = require('storm-mode.buffer')
    local targets, scope = {}, {}
    for _, file in ipairs(files) do
        local path = vim.fn.fnamemodify(vim.fn.expand(file), ':p')
        local bufnr = vim.fn.bufnr(path)
        local id = bufnr ~= -1 and Buffer.storm_id(bufnr) or nil
        if id then
            table.insert(targets, id)
            table.insert(scope, bufnr)
        else
            if bufnr ~= -1 then M.write_buffers(function(b) return b == bufnr end) end
            table.insert(targets, path)
            table.insert(scope, path)
        end
    end
    reload(targets, scope)
end

return M
