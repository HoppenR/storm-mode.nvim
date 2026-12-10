vim.opt.runtimepath:prepend(vim.env.STORM_MODE_NVIM_HOME)
vim.cmd.runtime('plugin/storm-mode.lua')

vim.lsp.config('storm', {
    settings = {
        storm = {
            compiler = vim.env.STORM_COMPILER,
            root = vim.env.STORM_ROOT,
            include = {
                { path = vim.env.STORM_MODE_NVIM_HOME .. '/spec/test_data/demo', package = 'demo' },
                { path = vim.env.STORM_MODE_NVIM_HOME .. '/spec/test_data/names', package = 'names' },
            },
        },
    },
})

vim.lsp.enable({ 'lua_ls', 'storm' })

vim.g.maplocalleader = [[\]]

local StormModeDevKeymaps = vim.api.nvim_create_augroup('StormModeDevKeymaps', { clear = true })
vim.api.nvim_create_autocmd('LspAttach', {
    group = StormModeDevKeymaps,
    callback = function(ev)
        local client = vim.lsp.get_client_by_id(ev.data.client_id)
        if not client or client.name ~= 'storm' then return end
        vim.lsp.completion.enable(true, client.id, ev.buf, { autotrigger = true })
        local function map(mode, lhs, cmd)
            local rhs = (mode == 'x' and ':' or '<Cmd>') .. 'Storm ' .. cmd .. '<CR>'
            vim.keymap.set(mode, lhs, rhs, { buffer = ev.buf, desc = 'Storm: ' .. cmd })
        end
        map('n', '<localleader>h', 'doc')
        map('n', '<localleader>e', 'eval')
        map('x', '<localleader>e', 'eval')
        map('n', '<localleader>i', 'repl')
        map('n', '<localleader>r', 'run cursor')
        map('n', '<localleader>R', 'run')
        map('n', '<localleader>u', 'reload')
        map('n', '<localleader>U', 'reload package')
        map('n', '<localleader>dc', 'debug content')
        map('n', '<localleader>dt', 'debug tree')
        map('n', '<localleader>de', 'debug error')
        vim.keymap.set('n', '<localleader>q', vim.diagnostic.setqflist, { buffer = ev.buf, desc = 'Storm: errors' })
    end,
})

vim.api.nvim_create_autocmd('LspDetach', {
    group = StormModeDevKeymaps,
    callback = function(ev)
        local client = vim.lsp.get_client_by_id(ev.data.client_id)
        if not client or client.name ~= 'storm' then return end
        for _, mode in ipairs({ 'n', 'x' }) do
            for _, m in ipairs(vim.api.nvim_buf_get_keymap(ev.buf, mode)) do
                if (m.desc or ''):find('^Storm: ') then vim.keymap.del(mode, m.lhs, { buffer = ev.buf }) end
            end
        end
    end,
})
