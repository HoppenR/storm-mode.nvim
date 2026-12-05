---@diagnostic disable: undefined-global, undefined-field, need-check-nil, param-type-mismatch, missing-parameter, duplicate-set-field, missing-fields
-- Storm buffers: the settings of the ftplugins (undone when the filetype
-- changes); 'indentexpr' and telling Storm where the cursor is while attached
local Buffer = require('storm-mode.buffer')
local Lsp = require('storm-mode.lsp')
local sym = require('storm-mode.protocol').sym

describe('Storm buffers', function()
    local bufnr

    before_each(function()
        vim.cmd.edit('spec/test_data/small_source.bs')
        bufnr = vim.api.nvim_get_current_buf()
    end)

    after_each(function() vim.api.nvim_buf_delete(bufnr, { force = true }) end)

    ---Change the filetype to one without an ftplugin: b:undo_ftplugin runs
    local function leave_filetype() vim.bo[bufnr].filetype = 'stormtestnone' end

    it('.bs files are Basic Storm, .bnf files Storm grammars', function()
        assert.are.equal('basicstorm', vim.bo[bufnr].filetype)
        assert.are.equal('stormbnf', vim.filetype.match({ filename = 'syntax.bnf' }))
    end)

    it('comment with // and /* */, without Storm; undone when the filetype changes', function()
        assert.are.equal('// %s', vim.bo[bufnr].commentstring)
        assert.are.equal('s1:/*,mb:*,ex:*/,://', vim.bo[bufnr].comments)
        assert.are.equal('', vim.bo[bufnr].indentexpr, "Storm's comes when it attaches")
        leave_filetype()
        assert.are.equal(vim.go.commentstring, vim.bo[bufnr].commentstring)
        assert.are.equal(vim.go.comments, vim.bo[bufnr].comments)
    end)

    it('comment grammars with // only', function()
        vim.bo[bufnr].filetype = 'stormbnf'
        assert.are.same({ '// %s', '://' }, { vim.bo[bufnr].commentstring, vim.bo[bufnr].comments })
    end)

    it("map no keys and leave 'tagfunc' alone: K, i_CTRL-S and CTRL-] are vim.lsp's", function()
        assert.are.equal('', vim.bo[bufnr].tagfunc)
        assert.are.same({}, vim.api.nvim_buf_get_keymap(bufnr, 'n'))
        assert.are.same({}, vim.api.nvim_buf_get_keymap(bufnr, 'i'))
    end)

    it('indent with tabs shown 4 wide; undone when the filetype changes', function()
        assert.are.same({ 4, 4 }, { vim.bo[bufnr].tabstop, vim.bo[bufnr].shiftwidth })
        leave_filetype()
        assert.are.same({ vim.go.tabstop, vim.go.shiftwidth }, { vim.bo[bufnr].tabstop, vim.bo[bufnr].shiftwidth })
    end)

    describe('with Storm', function()
        local points, big
        local Server = require('storm-mode.server')

        before_each(function()
            vim.cmd.edit('spec/test_data/big_source.bs')
            big = vim.api.nvim_get_current_buf()
            StormTest.start()
            -- What reaches Storm
            Server.trace = function(message)
                if message[1] == sym 'point' then table.insert(points, message) end
            end
        end)

        after_each(function()
            Server.trace = nil
            StormTest.stop()
            vim.api.nvim_buf_delete(big, { force = true })
        end)

        ---The `point` messages sent after moving to `row`
        local function points_after_moving_to(row)
            points = {}
            vim.api.nvim_win_set_cursor(0, { row, 0 })
            vim.api.nvim_exec_autocmds('CursorMoved', { buffer = big })
            return points
        end

        it("indent as Storm says while attached; 'indentexpr' is reset when Storm stops", function()
            assert.matches('storm%-mode%.buffer', vim.bo[big].indentexpr)
            StormTest.stop()
            assert.is_true(vim.wait(StormTest.TIMEOUT_MS, function() return not Lsp.is_running() end))
            assert.are.equal('', vim.bo[big].indentexpr)
        end)

        it("keep an 'indentexpr' set before Storm attaches", function()
            StormTest.stop()
            assert.is_true(vim.wait(StormTest.TIMEOUT_MS, function() return not Lsp.is_running() end))
            vim.bo[big].indentexpr = 'mine()'
            StormTest.start()
            assert.are.equal('mine()', vim.bo[big].indentexpr)
            StormTest.stop()
            assert.is_true(vim.wait(StormTest.TIMEOUT_MS, function() return not Lsp.is_running() end))
            assert.are.equal('mine()', vim.bo[big].indentexpr)
        end)

        it('tell Storm where the cursor is only after moving more than 500 characters', function()
            assert.are.same({}, points_after_moving_to(3), 'a short move')
            local last_row = vim.api.nvim_buf_line_count(big)
            local sent = points_after_moving_to(last_row)
            local before = vim.api.nvim_buf_get_lines(big, 0, last_row - 1, true)
            local chars = vim.fn.strchars(table.concat(before, '\n') .. '\n') -- Storm counts characters
            assert.are.same({ sym 'point', Buffer.storm_id(big), chars }, sent[1])
            assert.are.same({}, points_after_moving_to(last_row - 1), 'a short move from there')
        end)

        it('count an edit as telling Storm where the cursor is, like Storm does', function()
            local last_row = vim.api.nvim_buf_line_count(big)
            assert.are.equal(1, #points_after_moving_to(last_row))
            -- An edit at the start, away from the cursor: Storm now thinks the cursor is there
            vim.api.nvim_buf_set_text(big, 0, 0, 0, 0, { '// ' })
            assert.are.equal(1, #points_after_moving_to(last_row - 1), 'a short move tells Storm again')
        end)
    end)
end)
