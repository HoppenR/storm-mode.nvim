-- :checkhealth storm-mode
local M = {}

local Lsp = require('storm-mode.lsp')

---Problems in the `settings` of the config: unknown keys (with a typo, the
---default is used without a word) and wrong types
---@param settings table `settings` of the vim.lsp config
---@return string[] problems
---@return boolean usable whether the paths can be checked
function M.settings_problems(settings)
    local problems, usable = {}, true
    local function validate(name, value, type_name, optional)
        local ok, err = pcall(vim.validate, name, value, type_name, optional)
        if not ok then
            table.insert(problems, err)
            usable = false
        end
        return ok
    end
    -- vim.validate checks only the keys it's given
    local function unknown(name, t, known)
        for key in pairs(t) do
            if not vim.list_contains(known, key) then
                table.insert(problems, 'unknown setting ' .. name .. '.' .. key)
            end
        end
    end

    unknown('settings', settings, { 'storm' })
    local storm = settings.storm or {}
    unknown('settings.storm', storm, { 'compiler', 'root', 'include' })
    validate('settings.storm.compiler', storm.compiler, 'string', true)
    validate('settings.storm.root', storm.root, 'string', true)
    if not validate('settings.storm.include', storm.include, 'table', true) or not storm.include then
        return problems, usable
    end
    if not vim.islist(storm.include) then
        table.insert(problems, 'settings.storm.include: expected a list of { path = ..., package = ... }')
        return problems, false
    end
    for i, inc in ipairs(storm.include) do
        local name = ('settings.storm.include[%d]'):format(i)
        if validate(name, inc, 'table') then
            unknown(name, inc, { 'path', 'package' })
            validate(name .. '.package', inc.package, 'string')
            if
                validate(name .. '.path', inc.path, 'string') and not vim.startswith(vim.fs.normalize(inc.path), '/')
            then
                table.insert(problems, name .. '.path is relative to the working directory: ' .. inc.path)
            end
        end
    end
    return problems, usable
end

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
    local problems, usable = M.settings_problems(vim.lsp.config[Lsp.NAME].settings or {})
    for _, problem in ipairs(problems) do
        vim.health.warn(problem, 'see :help storm-mode.config')
    end
    local settings = Lsp.settings()
    if usable and check_paths(settings) then
        vim.health.ok('compiler: ' .. settings.compiler .. ', root: ' .. settings.root)
    end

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
