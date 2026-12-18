-- storm-mode's vim.lsp config: `vim.lsp.enable('storm')`
---@type vim.lsp.Config
return {
    cmd = function(dispatchers, config) return require('storm-mode.lsp').cmd(dispatchers, config) end,
    -- Change with vim.lsp.config('storm', { settings = { storm = { ... } } })
    settings = { storm = { compiler = '/usr/bin/storm', root = '/usr/lib/storm/', include = {} } },
    filetypes = { 'basicstorm', 'stormbnf' },
    -- In this order: a .storm file in a repository makes its own project
    root_markers = { '.storm', '.git' },
    handlers = {
        ['storm/output'] = function(...) return require('storm-mode.lsp').on_output(...) end,
    },
    -- What Storm's code actions run: a :Storm command
    commands = {
        storm = function(...) return require('storm-mode.lsp').storm_command(...) end,
    },
    -- The one for the root, unless it is quitting
    reuse_client = function(client, config)
        return client.name == config.name and client.root_dir == config.root_dir and not client:is_stopped()
    end,
    exit_timeout = 2000,
    -- Storm colors right after an edit: send edits right away
    flags = { debounce_text_changes = 0 },
}
