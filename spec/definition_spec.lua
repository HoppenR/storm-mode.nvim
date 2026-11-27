---@diagnostic disable: undefined-global, undefined-field, need-check-nil
-- Go to definition (gd, <C-]>, the tag stack) with Storm
local Lsp = require('storm-mode.lsp')

local function wait(cond, ms) return vim.wait(ms or StormTest.TIMEOUT_MS, cond, 20) end

-- spec/test_data/names/main.bs (the `names` package):
--   5 	greetAll();
--   6 	Url u = cwdUrl();            (use core:io)
--   7 	print(shout(u.toS));         (shout: use names:util)
--   8 	Int count = 1;
--   9 	count = count + 1;
--  12 void greetAll() {
describe('go to definition', function()
    local main, out

    local function cursor() return vim.api.nvim_win_get_cursor(0) end
    local function file() return vim.fn.fnamemodify(vim.api.nvim_buf_get_name(0), ':t') end

    setup(function()
        require('storm-mode').setup({
            compiler = os.getenv('STORM_COMPILER'),
            root = os.getenv('STORM_ROOT'),
            include = { { path = 'spec/test_data/names', package = 'names' } },
        })
        vim.cmd.edit('spec/test_data/names/main.bs')
        main = vim.api.nvim_get_current_buf()
        vim.cmd.Storm('start')
    end)

    teardown(function()
        vim.cmd.Storm('quit')
        wait(function() return not Lsp.is_running() end)
        local tools = vim.fn.bufnr('spec/test_data/names/util/tools.bs')
        if tools ~= -1 then vim.api.nvim_buf_delete(tools, { force = true }) end
        vim.api.nvim_buf_delete(main, { force = true })
        require('storm-mode').setup({ include = {} })
    end)

    before_each(function()
        vim.api.nvim_set_current_buf(main)
        vim.fn.settagstack(0, { items = {} })
        out = StormTest.record()
    end)

    after_each(function() out.restore() end)

    it('gd jumps to a definition in the same file, and the tag stack goes back', function()
        vim.api.nvim_win_set_cursor(0, { 5, 2 })
        vim.cmd('normal gd')
        assert.are.same({ 12, 0 }, cursor())
        vim.cmd('pop')
        assert.are.same({ 5, 2 }, cursor())
    end)

    it('<C-]> goes to the definition through the tagfunc', function()
        vim.api.nvim_win_set_cursor(0, { 5, 2 })
        vim.cmd('execute "normal \\<C-]>"')
        assert.are.same({ 12, 0 }, cursor())
    end)

    it('finds names in the packages the file uses', function()
        vim.api.nvim_win_set_cursor(0, { 7, 9 })
        vim.cmd('normal gd')
        assert.are.equal('tools.bs', file())
        assert.are.same({ 1, 0 }, cursor())
        vim.cmd('pop')
        assert.are.equal('main.bs', file())
    end)

    it("says which header defines a name in Storm's C++ code", function()
        vim.api.nvim_win_set_cursor(0, { 7, 2 })
        vim.cmd('normal gd')
        assert.are.same({ 7, 2 }, cursor())
        assert.matches("print is defined in Storm's C%+%+ source %(Compiler/Lib/Io%.h%)", out.text())
        vim.api.nvim_win_set_cursor(0, { 6, 1 })
        vim.cmd('normal gd')
        assert.matches("Url is defined in Storm's C%+%+ source", out.text(), nil, 'found through use core:io')
    end)

    it("falls back to Vim's gd for names Storm doesn't know, like local variables", function()
        vim.api.nvim_win_set_cursor(0, { 9, 2 })
        vim.cmd('normal gd')
        assert.are.same({ 8, 5 }, cursor())
    end)
end)
