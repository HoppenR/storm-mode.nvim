-- The REPL buffer (:Storm repl): Storm's names for CTRL-X CTRL-O, CTRL-N and 'autocomplete'
if vim.b.did_ftplugin then return end
vim.b.did_ftplugin = 1

vim.bo.omnifunc = "v:lua.require'storm-mode.complete'.omnifunc"
vim.opt_local.complete:prepend('o')
vim.b.undo_ftplugin = 'setl ofu< cpt<'
