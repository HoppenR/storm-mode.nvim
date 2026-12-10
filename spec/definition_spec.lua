---@diagnostic disable: undefined-global, undefined-field, need-check-nil
-- Go to definition (textDocument/definition: <C-]>, vim.lsp.buf.definition) with Storm
local Lsp = require('storm-mode.lsp')

local function wait(cond, ms) return vim.wait(ms or StormTest.TIMEOUT_MS, cond, 20) end

-- spec/test_data/names/main.bs (the `names` package):
--   5 	greetAll();
--   6 	Url u = cwdUrl();            (use core:io)
--   7 	print(shout(u.toS));         (shout: use names:util)
--  12 void greetAll() {
describe('go to definition', function()
    local main, out

    local function cursor() return vim.api.nvim_win_get_cursor(0) end
    ---Storm 0.9 points at the name of a definition, older Storms at its line
    ---@param col integer where Storm put it (0-based)
    ---@param name_col integer the column of the name
    local function at_definition(col, name_col) return col == 0 or col == name_col end
    local function file() return vim.fn.fnamemodify(vim.api.nvim_buf_get_name(0), ':t') end
    ---Definitions of the name on column `col` of line `row` (1-based)
    local function definition(row, col) return StormTest.request(main, 'textDocument/definition', row - 1, col) end

    setup(function()
        StormTest.settings({ include = { { path = 'spec/test_data/names', package = 'names' } } })
        vim.cmd.edit('spec/test_data/names/main.bs')
        main = vim.api.nvim_get_current_buf()
        StormTest.start()
    end)

    teardown(function()
        StormTest.stop()
        wait(function() return not Lsp.is_running() end)
        local tools = vim.fn.bufnr('spec/test_data/names/util/tools.bs')
        if tools ~= -1 then vim.api.nvim_buf_delete(tools, { force = true }) end
        vim.api.nvim_buf_delete(main, { force = true })
        StormTest.settings({ include = {} })
    end)

    before_each(function()
        vim.api.nvim_set_current_buf(main)
        vim.fn.settagstack(0, { items = {} })
        out = StormTest.record()
    end)

    after_each(function() out.restore() end)

    it('gives the location of a definition in the same file', function()
        local locations = definition(5, 2)
        assert.are.equal(1, #locations)
        assert.are.equal(vim.uri_from_bufnr(main), locations[1].uri)
        assert.are.equal(11, locations[1].range.start.line)
        assert.is_true(at_definition(locations[1].range.start.character, 5), 'greetAll')
    end)

    it("<C-]> goes to the definition through Neovim's tagfunc, and the tag stack goes back", function()
        local expected = vim.fn.has('nvim-0.13') == 1 and vim.lsp.tagfunc or 'v:lua.vim.lsp.tagfunc'
        assert.are.equal(expected, vim.bo[main].tagfunc)
        vim.api.nvim_win_set_cursor(0, { 5, 2 })
        vim.cmd('execute "normal \\<C-]>"')
        assert.are.equal(12, cursor()[1])
        assert.is_true(at_definition(cursor()[2], 5), 'greetAll')
        vim.cmd('pop')
        assert.are.same({ 5, 2 }, cursor())
    end)

    it('finds names in the packages the file uses', function()
        vim.api.nvim_win_set_cursor(0, { 7, 9 })
        vim.cmd('execute "normal \\<C-]>"')
        assert.are.equal('tools.bs', file())
        assert.are.equal(1, cursor()[1])
        assert.is_true(at_definition(cursor()[2], 4), 'shout')
        vim.cmd('pop')
        assert.are.equal('main.bs', file())
    end)

    it("says which header defines a name in Storm's C++ code", function()
        assert.are.same({}, definition(7, 2))
        assert.is_true(out.wait_for("print is defined in Storm's C%+%+ source %(Compiler/Lib/Io%.h%)"))
        assert.are.same({}, definition(6, 1))
        assert.is_true(out.wait_for("Url is defined in Storm's C%+%+ source"), 'found through use core:io')
    end)

    it(
        "doesn't map gd: that's the user's (e.g. vim.lsp.buf.definition)",
        function() assert.are.equal('', vim.fn.maparg('gd', 'n')) end
    )
end)
