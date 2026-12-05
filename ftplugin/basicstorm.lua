-- Basic Storm (.bs); Storm's own features come when it attaches (storm-mode.buffer)
if vim.b.did_ftplugin then return end
vim.b.did_ftplugin = 1

vim.bo.commentstring = '// %s'
vim.bo.comments = 's1:/*,mb:*,ex:*/,://'
vim.bo.tabstop = 4
vim.bo.shiftwidth = 4
vim.b.undo_ftplugin = 'setl cms< com< ts< sw<'
