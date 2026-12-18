-- Documentation views (:Storm doc): long lines wrap at words
if vim.b.did_ftplugin then return end
vim.b.did_ftplugin = 1

vim.opt_local.wrap = true
vim.opt_local.linebreak = true
vim.b.undo_ftplugin = 'setl wrap< lbr<'
