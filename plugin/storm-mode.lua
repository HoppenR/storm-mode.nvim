-- Defines :Storm and the <Plug> mappings; setup() is optional
if vim.fn.has('nvim-0.12') == 0 then
    vim.notify('storm-mode.nvim requires Neovim 0.12 or newer', vim.log.levels.ERROR)
    return
end
require('storm-mode.commands')
