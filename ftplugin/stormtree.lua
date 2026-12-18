-- Storm's syntax tree (:Storm debug tree): a tab per level shown 1 wide, a fold per level
if vim.b.did_ftplugin then return end
vim.b.did_ftplugin = 1

vim.bo.tabstop = 1
vim.bo.shiftwidth = 0
vim.opt_local.foldmethod = 'indent'
vim.opt_local.foldlevel = 99
vim.opt_local.wrap = false
vim.opt_local.scrolloff = 5
vim.opt_local.cursorline = true
vim.b.undo_ftplugin = 'setl ts< sw< fdm< fdl< wrap< so< cul<'
