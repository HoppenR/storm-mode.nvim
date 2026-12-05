-- :checkhealth storm-mode
local M = {}

local Lsp = require('storm-mode.lsp')

---@param settings storm-mode.settings
---@return boolean
local function check_paths(settings)
    local ok = true
    local compiler = vim.uv.fs_stat(settings.compiler)
    if not compiler or compiler.type ~= 'file' or not vim.uv.fs_access(settings.compiler, 'X') then
        vim.health.warn('compiler is not an executable: ' .. settings.compiler, 'see :help storm-mode.config')
        ok = false
    end
    local root = vim.uv.fs_stat(settings.root)
    if not root or root.type ~= 'directory' then
        vim.health.warn('root is not a directory: ' .. settings.root, 'see :help storm-mode.config')
        ok = false
    end
    for _, inc in ipairs(settings.include) do
        local stat = vim.uv.fs_stat(vim.fn.fnamemodify(inc.path, ':p'))
        if not stat or stat.type ~= 'directory' then
            vim.health.warn(string.format('include path for package %s is not a directory: %s', inc.package, inc.path))
            ok = false
        end
    end
    return ok
end

function M.check()
    vim.health.start('Neovim')
    if vim.fn.has('nvim-0.12') == 1 then
        vim.health.ok('0.12 or newer')
    else
        vim.health.error('storm-mode.nvim requires Neovim 0.12 or newer')
    end
    if vim.fn.exists(':Storm') ~= 2 then vim.health.error('The plugin is not loaded (no :Storm command)') end

    vim.health.start('Settings')
    local settings = Lsp.settings()
    if check_paths(settings) then vim.health.ok('compiler: ' .. settings.compiler .. ', root: ' .. settings.root) end

    vim.health.start('Storm')
    local bs = vim.filetype.match({ filename = 'x.bs' })
    if bs == 'basicstorm' then
        vim.health.ok('.bs files are basicstorm')
    else
        vim.health.warn('.bs files are ' .. tostring(bs), 'see :help storm-mode.filetypes')
    end
    if vim.lsp.is_enabled(Lsp.NAME) then
        vim.health.ok('enabled (vim.lsp.enable)')
    else
        vim.health.info('not enabled, see :help storm-mode.start')
    end
    local clients = vim.lsp.get_clients({ name = Lsp.NAME })
    for _, client in ipairs(clients) do
        local args =
            table.concat(Lsp.compiler_args(client.settings.storm --[[@as storm-mode.settings]], client.root_dir), ' ')
        vim.health.ok(string.format('running for %s: %s', client.root_dir or 'files outside a project', args))
    end
    if #clients == 0 then vim.health.info('not running') end
end

return M
