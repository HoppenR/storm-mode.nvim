---@diagnostic disable: undefined-global, undefined-field, need-check-nil, param-type-mismatch, missing-parameter, duplicate-set-field, missing-fields
-- Indentation as Storm says ('indentexpr', storm/indent)
local Lsp = require('storm-mode.lsp')

describe('indentation', function()
    local bufnr

    before_each(function()
        vim.cmd.edit('spec/test_data/indent.bs')
        bufnr = vim.api.nvim_get_current_buf()
        vim.bo[bufnr].shiftwidth = 4
        vim.bo[bufnr].expandtab = true
        StormTest.start()
    end)

    after_each(function()
        StormTest.stop()
        vim.wait(3000, function() return not Lsp.is_running() end)
        vim.api.nvim_buf_delete(bufnr, { force = true })
    end)

    it('gg=G indents as Storm says', function()
        vim.cmd('silent normal! gg=G')
        assert.are.same({
            'Int addTwoNumbers(Int lhs, Int rhs) {',
            '    return lhs + rhs;',
            '}',
            '',
            'void loop() {',
            '    for (Int i = 0; i < 10; i++) {',
            '        print(i.toS);',
            '    }',
            '    Str s = "a" +',
            '    "b";',
            '}',
        }, vim.api.nvim_buf_get_lines(bufnr, 0, -1, false))
    end)

    it('indents new lines and re-indents a typed }', function()
        vim.cmd('silent normal! gg=G')
        -- Open a line inside the for loop and close a new block
        vim.api.nvim_feedkeys(vim.keycode('7Goif (i == 2) {<CR>break;<CR>}<Esc>'), 'tx', false)
        assert.are.same({
            '        print(i.toS);',
            '        if (i == 2) {',
            '            break;',
            '        }',
            '    }',
        }, vim.api.nvim_buf_get_lines(bufnr, 6, 11, false))
    end)

    it('indents to the column of a character when Storm answers `as`', function()
        -- Line 9 is `Str s = "a" +`: indent line 10 as the `"` of "a". Storm
        -- answers this line with a level: stubbed.
        local request_stub = stub(Lsp, 'request_sync').returns({ line = 8, character = 8 })
        vim.cmd('silent normal! 10G==')
        request_stub:revert()
        assert.are.equal('        "b";', vim.api.nvim_buf_get_lines(bufnr, 9, 10, false)[1])
    end)

    it("doesn't ask Storm while typing a : (Neovim's default 'indentkeys')", function()
        local Buffer = require('storm-mode.buffer')
        local indentexpr, calls = Buffer.indentexpr, 0
        Buffer.indentexpr = function(...)
            calls = calls + 1
            return indentexpr(...)
        end
        finally(function() Buffer.indentexpr = indentexpr end)
        -- `:` re-indents only after a C label or case; Storm uses it in names
        vim.api.nvim_win_set_cursor(0, { 2, 0 })
        vim.api.nvim_feedkeys(vim.keycode('Ause core:io; x = a ? b : c<Esc>'), 'xt', false)
        assert.are.equal(0, calls)
    end)

    it('indents a negative level (a label-like `a:`) as 0', function()
        local Server = require('storm-mode.server')
        -- Storm sends -1 as 0x1FFFFFFF
        assert.are.same(
            { 0, 0, 3 },
            { Server.indent_level(0x1FFFFFFF), Server.indent_level(0), Server.indent_level(3) }
        )
        local last = vim.api.nvim_buf_line_count(bufnr)
        vim.api.nvim_win_set_cursor(0, { last, 0 })
        vim.api.nvim_feedkeys(vim.keycode('oa:b<Esc>'), 'xt', false)
        finally(function() vim.api.nvim_buf_set_lines(bufnr, last, last + 1, false, {}) end)
        assert.are.equal('a:b', vim.api.nvim_buf_get_lines(bufnr, last, last + 1, false)[1])
    end)

    it('keeps the indentation when Storm does not answer', function()
        local request_stub = stub(Lsp, 'request_sync').returns(nil, 'timeout')
        vim.api.nvim_buf_set_lines(bufnr, 1, 2, false, { '  return lhs + rhs;' })
        vim.cmd('silent normal! 2G==')
        request_stub:revert()
        assert.are.equal('  return lhs + rhs;', vim.api.nvim_buf_get_lines(bufnr, 1, 2, false)[1])
    end)
end)
