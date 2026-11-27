local M = {}

---@class storm-mode.setupOpts
---@field compiler? string
---@field highlights? storm-mode.setupOpts.highlights
---@field root? string
---@field include? storm-mode.config.include[] packages outside the root, passed as `-I package path`
---@field diagnostics? boolean check buffers for syntax errors after changes (default true)
---@field indent_width? integer|false 'tabstop' and 'shiftwidth' in storm-mode buffers (default 4)
---@field autocomplete_min_chars? integer with 'autocomplete', characters typed before names are completed (default 1)

---@class storm-mode.setupOpts.highlights
---@field comment? string
---@field delimiter? string
---@field string? string
---@field constant? string
---@field keyword? string
---@field fn-name? string
---@field var-name? string
---@field type-name? string

---Whether Storm is running, for a statusline. Changes are announced with the
---autocommands `User StormStarted` and `User StormStopped`.
---@return 'running'|'stopped'
function M.status() return require('storm-mode.lsp').is_running() and 'running' or 'stopped' end

---Configure storm-mode
---@param opts? storm-mode.setupOpts
function M.setup(opts)
    local Config = require('storm-mode.config')
    Config.configure(opts)
end

-- :Storm and the <Plug> mappings (also loaded by plugin/storm-mode.lua), for
-- setups that require the module without sourcing plugin/
require('storm-mode.commands')

return M
