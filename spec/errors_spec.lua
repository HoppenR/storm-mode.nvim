---@diagnostic disable: undefined-global, undefined-field, need-check-nil, param-type-mismatch, missing-parameter, duplicate-set-field, missing-fields
-- Storm's error messages: parsing them, and Storm's errors as diagnostics
local Errors = require('storm-mode.errors')
local Lsp = require('storm-mode.lsp')

local function wait(cond, ms) return vim.wait(ms or StormTest.TIMEOUT_MS, cond, 20) end

describe('error parsing', function()
    local path = vim.fn.fnamemodify('spec/test_data/small_source.bs', ':p')

    it('finds error locations', function()
        -- small_source.bs: line 2 starts at character 38, `lhs` at 49-52
        local items = Errors.parse(table.concat({
            'Some output',
            '@' .. path .. '(49-52): Type error: No such thing',
            '  p1> @' .. path .. '(0): Syntax error: Unexpected thing',
            '@' .. path .. '(38-39): here',
            '@/does/not/exist.bs(1-2): Syntax error: Missing',
            '@' .. path .. '(3-4): not an error',
        }, '\n'))
        assert.are.same({
            {
                filename = path,
                lnum = 2,
                col = 12,
                end_lnum = 2,
                end_col = 15,
                text = 'Type error: No such thing',
                type = 'E',
            },
            { filename = path, lnum = 1, col = 1, text = 'Syntax error: Unexpected thing', type = 'E' },
            { filename = path, lnum = 2, col = 1, end_lnum = 2, end_col = 2, text = 'here', type = 'I' },
        }, items)
    end)

    it('condenses the list of expected tokens', function()
        local lines = { '@' .. path .. "(37-38): Syntax error: Unexpected '}'. Expected:" }
        for i = 1, 8 do
            table.insert(lines, '  "t' .. i .. '"')
        end
        table.insert(lines, 'after the list')
        local items = Errors.parse(table.concat(lines, '\n'))
        assert.are.equal(1, #items)
        assert.are.equal(
            [[Syntax error: Unexpected '}'. Expected: "t1", "t2", "t3", "t4", "t5" (+3 more)]],
            items[1].text
        )
    end)

    it('turns an error into an LSP diagnostic, counting characters', function()
        local file = vim.fn.tempname() .. '.bs'
        local lines = { 'Str s = "ü" + x;' }
        vim.fn.writefile(lines, file)
        local item = Errors.parse('@' .. file .. '(14-15): Type error: X\n')[1]
        local diagnostic = Errors.to_lsp(item, function(row) return lines[row + 1] end)
        assert.are.same({ line = 0, character = 14 }, diagnostic.range.start)
        assert.are.same({ line = 0, character = 15 }, diagnostic.range['end'])
        assert.are.equal(vim.lsp.protocol.DiagnosticSeverity.Error, diagnostic.severity)
        assert.are.equal('storm', diagnostic.source)
    end)

    it(
        'skips locations in evaluated expressions',
        function() assert.are.same({}, Errors.parse('@./(2-3): Syntax error: Can not find an implementation')) end
    )
end)

describe('errors from Storm', function()
    local bufnr, out

    before_each(function()
        vim.cmd('silent! only')
        vim.cmd.edit('spec/test_data/small_source.bs')
        bufnr = vim.api.nvim_get_current_buf()
        StormTest.start()
        vim.fn.setqflist({}, 'f')
        out = StormTest.record()
    end)

    after_each(function()
        out.restore()
        vim.cmd('silent! cclose')
        StormTest.stop()
        wait(function() return not Lsp.is_running() end)
        vim.api.nvim_buf_delete(bufnr, { force = true })
    end)

    ---The syntax errors (vim.lsp's diagnostics from the server)
    local function syntax_diagnostics()
        return vim.tbl_filter(function(d) return d.source == 'storm' end, vim.diagnostic.get(bufnr))
    end
    local function break_buffer() vim.api.nvim_buf_set_lines(bufnr, 1, 2, false, { '    return lhs + ;' }) end
    local function fix_buffer() vim.api.nvim_buf_set_lines(bufnr, 1, 2, false, { '    return lhs + rhs;' }) end

    it('reports syntax errors after every change (vim.lsp pulls them), without the quickfix list', function()
        break_buffer()
        assert.is_true(wait(function() return #syntax_diagnostics() == 1 end))
        local diagnostic = syntax_diagnostics()[1]
        assert.are.equal(1, diagnostic.lnum)
        assert.are.equal(vim.diagnostic.severity.ERROR, diagnostic.severity)
        assert.matches('Syntax error', diagnostic.message)
        assert.are.same({}, vim.fn.getqflist(), 'the quickfix list is left alone')

        fix_buffer()
        assert.is_true(wait(function() return #syntax_diagnostics() == 0 end))
        assert.are.same({}, out.echoes, 'checks print nothing')
    end)

    it('removes the diagnostics when the buffer is no longer a Storm buffer', function()
        break_buffer()
        assert.is_true(wait(function() return #syntax_diagnostics() == 1 end))
        vim.bo[bufnr].filetype = 'stormtestnone'
        assert.is_true(wait(function() return #syntax_diagnostics() == 0 end))
    end)

    it(':Storm debug error prints what Storm says', function()
        break_buffer()
        vim.cmd.Storm({ 'debug', 'error' })
        assert.is_true(out.wait_for('Syntax error'))
        assert.matches('Expected:', out.echoes[1].text, 'the raw output')
        assert.are.equal('list_cmd', out.echoes[1].kind)
    end)
end)
