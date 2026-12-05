-- Storm's filetypes, :Storm, and Storm's features in the buffers it attaches to
if vim.fn.has('nvim-0.12') == 0 then
    vim.notify('storm-mode.nvim requires Neovim 0.12 or newer', vim.log.levels.ERROR)
    return
end

vim.filetype.add({ extension = { bs = 'basicstorm', bnf = 'stormbnf' } })
require('storm-mode.commands')

local group = vim.api.nvim_create_augroup('storm-mode.attach', { clear = true })
for event, fn in pairs({ LspAttach = 'attach', LspDetach = 'detach' }) do
    vim.api.nvim_create_autocmd(event, {
        group = group,
        callback = function(ev)
            local client = vim.lsp.get_client_by_id(ev.data.client_id)
            if client and client.name == 'storm' then require('storm-mode.buffer')[fn](ev.buf) end
        end,
    })
end
