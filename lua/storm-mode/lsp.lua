-- Starting Storm (lsp/storm.lua's cmd), and requests to the Storm of a buffer
local M = {}

---The vim.lsp client name
M.NAME = 'storm'

---What a command says when its buffer has no Storm
M.NOT_RUNNING = 'not running for this buffer, see :lsp enable storm'

---The project root of a buffer, as vim.lsp.enable finds it (`root_markers`)
---@param bufnr integer
---@return string?
function M.root(bufnr)
    if vim.api.nvim_buf_get_name(bufnr) == '' then return nil end
    return vim.fs.root(bufnr, vim.lsp.config[M.NAME].root_markers or {})
end

---The buffer whose Storm a buffer uses: the REPL buffer uses its source's
---@param bufnr? integer default: the current buffer
---@return integer
local function source_of(bufnr)
    bufnr = bufnr or vim.api.nvim_get_current_buf()
    local repl = package.loaded['storm-mode.repl']
    if repl and repl.buf() == bufnr and repl.source() then return repl.source() end
    return bufnr
end

---The Storm (vim.lsp client) a buffer is attached to
---@param bufnr? integer default: the current buffer
---@return vim.lsp.Client?
function M.client(bufnr) return vim.lsp.get_clients({ name = M.NAME, bufnr = source_of(bufnr) })[1] end

---Whether a Storm runs: for a buffer, or any
---@param bufnr? integer
---@return boolean
function M.is_running(bufnr)
    if bufnr then return M.client(bufnr) ~= nil end
    return #vim.lsp.get_clients({ name = M.NAME }) > 0
end

---@alias storm-mode.lsp.callback fun(result: table?, err: string?)

---Requests that want Storm's output as it arrives, by token
---@type table<integer, fun(chunk: string)>
local streams = {}
local next_token = 0

---Where the output of the code `run` started goes
---@type fun(chunk: string)?
local run_output

---@param on_text fun(chunk: string)?
function M.set_output_stream(on_text) run_output = on_text end

---Send a request to the Storm of `bufnr` (default: the current buffer's)
---@param bufnr integer?
---@param method string
---@param params table
---@param callback storm-mode.lsp.callback the result, or nil and an error
---@param on_text? fun(chunk: string) what Storm prints, as it arrives
function M.request(bufnr, method, params, callback, on_text)
    bufnr = source_of(bufnr)
    local client = M.client(bufnr)
    if not client then return callback(nil, M.NOT_RUNNING) end
    local token
    if on_text then
        next_token = next_token + 1
        token = next_token
        streams[token] = on_text
        params = vim.tbl_extend('force', params, { token = token })
    end
    local ok = client:request(method, params, function(err, result)
        if token then streams[token] = nil end
        if err then return callback(nil, err.message) end
        callback(result)
    end, bufnr)
    if not ok then
        if token then streams[token] = nil end
        callback(nil, M.NOT_RUNNING)
    end
end

---M.request, waiting for the result; a late result is dropped
---@param bufnr integer?
---@param method string
---@param params table
---@param timeout_ms integer
---@return any result
---@return string? err
function M.request_sync(bufnr, method, params, timeout_ms)
    local done, result, err = false, nil, nil
    M.request(bufnr, method, params, function(r, e)
        done, result, err = true, r, e
    end)
    vim.wait(timeout_ms, function() return done end, 5)
    if not done then return nil, 'timeout' end
    return result, err
end

---Send a notification to the Storm of `bufnr`; nothing if it has none
---@param bufnr integer?
---@param method string
---@param params table
function M.notify(bufnr, method, params)
    local client = M.client(bufnr)
    if client then client:notify(method, params) end
end

---Whether `path` is `dir` or inside it
---@param path string
---@param dir string
---@return boolean
local function inside(path, dir)
    path, dir = vim.fs.normalize(vim.fn.fnamemodify(path, ':p')), vim.fs.normalize(vim.fn.fnamemodify(dir, ':p'))
    return path == dir or vim.startswith(path, dir:gsub('/$', '') .. '/')
end

---The package name of a project root: the first line of `.storm/package`,
---or the directory's name.
---@param root string
---@return string
function M.package_name(root)
    local marker = vim.fs.joinpath(root, '.storm')
    if vim.fn.isdirectory(marker) == 1 then marker = vim.fs.joinpath(marker, 'package') end
    local first = vim.fn.filereadable(marker) == 1 and vim.trim(vim.fn.readfile(marker, '', 1)[1] or '') or ''
    if first ~= '' then return first end
    local name = vim.fs.basename(vim.fs.normalize(root)):gsub('[^%w_]', '_')
    return name:match('^%d') and '_' .. name or name
end

---@class storm-mode.settings
---@field compiler string the Storm binary
---@field root string Storm's root directory
---@field include {path: string, package: string}[] packages for every Storm

---The settings in effect (`settings.storm` of the config)
---@return storm-mode.settings
function M.settings() return vim.lsp.config[M.NAME].settings.storm end

---Command line arguments for Storm: a project root is a package too, unless
---Storm knows it already (`root`, `include`)
---@param settings storm-mode.settings
---@param root_dir? string
---@return string[]
function M.compiler_args(settings, root_dir)
    local args = { '-r', settings.root }
    for _, inc in ipairs(settings.include) do
        vim.list_extend(args, { '-I', inc.package, vim.fn.fnamemodify(inc.path, ':p') })
    end
    local function known(dir)
        return inside(dir, settings.root)
            or vim.iter(settings.include):any(function(inc) return inside(dir, inc.path) end)
    end
    if root_dir and not known(root_dir) then
        vim.list_extend(args, { '-I', M.package_name(root_dir), vim.fn.fnamemodify(root_dir, ':p') })
    end
    table.insert(args, '--server')
    return args
end

---`cmd` of the vim.lsp config (lsp/storm.lua): Storm, with an in-process server
---@param dispatchers vim.lsp.rpc.Dispatchers
---@param config vim.lsp.ClientConfig
---@return vim.lsp.rpc.PublicClient
function M.cmd(dispatchers, config)
    local settings = config.settings.storm --[[@as storm-mode.settings]]
    if vim.uv.fs_stat(settings.compiler) == nil then error('`storm` binary not found: ' .. settings.compiler) end
    local argv = { settings.compiler, unpack(M.compiler_args(settings, config.root_dir)) }
    return require('storm-mode.server').cmd(argv)(dispatchers)
end

---The `storm/output` handler (lsp/storm.lua): Storm's output to its command
---@param params {text: string, token?: integer}
function M.on_output(_, params)
    local on_text = params.token and streams[params.token] or (not params.token and run_output)
    if on_text then on_text(params.text) end
end

---The `storm` command (lsp/storm.lua) of Storm's code actions: `:Storm` with
---their arguments (and range), in a window of the buffer they were offered for
---@param command lsp.Command
---@param ctx {bufnr: integer}
function M.storm_command(command, ctx)
    local storm = (command.arguments or {})[1] --[[@as {args: string[], range?: integer[]}?]]
    if not storm then return end
    local win = vim.api.nvim_get_current_buf() == ctx.bufnr and vim.api.nvim_get_current_win()
        or vim.fn.bufwinid(ctx.bufnr)
    if win == -1 then return end
    vim.api.nvim_win_call(win, function() vim.cmd({ cmd = 'Storm', args = storm.args, range = storm.range }) end)
end

---Whether a buffer has one of Storm's filetypes (`filetypes` of the config)
---@param bufnr integer
---@return boolean
function M.is_storm_buffer(bufnr)
    return vim.tbl_contains(vim.lsp.config[M.NAME].filetypes or {}, vim.bo[bufnr].filetype)
end

return M
