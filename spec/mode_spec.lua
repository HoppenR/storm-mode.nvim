---@diagnostic disable: undefined-global, undefined-field, need-check-nil, param-type-mismatch, missing-parameter, duplicate-set-field, missing-fields
-- Turning storm-mode on and off for a buffer, without Storm (stubbed out)
local Buffer = require('storm-mode.buffer')
local Lsp = require('storm-mode.lsp')
local sym = require('storm-mode.protocol').sym

describe('storm-mode', function()
    local lsp_send_stub, lsp_start_stub
    local bufnr

    setup(function()
        lsp_send_stub = stub.new(Lsp, 'send')
        -- set_mode and flush start Storm; these tests don't use a real one
        lsp_start_stub = stub.new(Lsp, 'start')
    end)

    teardown(function()
        lsp_send_stub:revert()
        lsp_start_stub:revert()
    end)

    before_each(function()
        lsp_send_stub:clear()
        lsp_start_stub:clear()
        vim.cmd.edit('spec/test_data/small_source.bs')
        bufnr = vim.api.nvim_get_current_buf()
    end)

    after_each(function() vim.api.nvim_buf_delete(bufnr, { force = true }) end)

    it('set_mode twice does not attach twice', function()
        Buffer.set_mode(bufnr)
        Buffer.set_mode(bufnr)
        local before = Buffer._debug_state(bufnr).last_edit_id
        vim.api.nvim_buf_set_text(bufnr, 0, 0, 0, 0, { 'X' })
        assert.are.equal(before + 1, Buffer._debug_state(bufnr).last_edit_id)
    end)

    it('sets indentexpr and K, and restores them when unset', function()
        vim.bo[bufnr].indentexpr = 'old_indent()'
        vim.bo[bufnr].omnifunc = 'old_omni'
        Buffer.set_mode(bufnr)
        assert.matches('storm%-mode%.buffer', vim.bo[bufnr].indentexpr)
        assert.are.equal('old_omni', vim.bo[bufnr].omnifunc, "'omnifunc' isn't used")
        assert.are.equal('<Plug>(storm-doc-hover)', vim.fn.maparg('K', 'n'))

        Buffer.apply_colors(Buffer.storm_id(bufnr), { { 3, sym 'type-name' } }, 0, 0)
        local colors_ns = vim.api.nvim_get_namespaces()['storm-mode']
        assert.are.equal(1, #vim.api.nvim_buf_get_extmarks(bufnr, colors_ns, 0, -1, {}))
        local running_stub = stub(Lsp, 'is_running').returns(true) -- close is only sent to a running Storm
        Buffer.unset_mode(bufnr)
        running_stub:revert()
        assert.are.equal('old_indent()', vim.bo[bufnr].indentexpr)
        assert.are.equal('old_omni', vim.bo[bufnr].omnifunc)
        assert.are.equal('', vim.fn.maparg('K', 'n'))
        assert.are.same({}, vim.api.nvim_buf_get_extmarks(bufnr, colors_ns, 0, -1, {}), 'colors are removed')
        assert.stub(lsp_send_stub).was_called_with(match.is_messagetype(sym 'close'))
    end)

    it('sets tagfunc, gd and i_CTRL-S, and restores them when unset', function()
        vim.bo[bufnr].tagfunc = 'old_tags'
        Buffer.set_mode(bufnr)
        assert.matches('storm%-mode%.definition', vim.bo[bufnr].tagfunc)
        assert.are.equal('<Plug>(storm-definition)', vim.fn.maparg('gd', 'n'))
        assert.are.equal('<Plug>(storm-signature)', vim.fn.maparg('<C-s>', 'i'), "replaces Neovim's default")
        Buffer.unset_mode(bufnr)
        assert.are.equal('old_tags', vim.bo[bufnr].tagfunc)
        assert.are.equal('', vim.fn.maparg('gd', 'n'))
        local default = vim.fn.maparg('<C-s>', 'i', false, true)
        assert.are.equal('vim.lsp.buf.signature_help()', default.desc, "Neovim's default is back")
    end)

    it('does not override gd and i_CTRL-S mappings the user has', function()
        local default = vim.fn.maparg('<C-S>', 'i', false, true) -- Neovim's, put back below
        vim.keymap.set('n', 'gd', '<Nop>', { buffer = bufnr })
        vim.keymap.set('i', '<C-S>', '<Nop>') -- global, and written differently
        Buffer.set_mode(bufnr)
        assert.are.equal('<Nop>', vim.fn.maparg('gd', 'n'))
        assert.are.equal('<Nop>', vim.fn.maparg('<C-s>', 'i'))
        Buffer.unset_mode(bufnr)
        assert.are.equal('<Nop>', vim.fn.maparg('gd', 'n'))
        vim.keymap.del('i', '<C-S>')
        if not vim.tbl_isempty(default) then vim.fn.mapset(default) end
    end)

    it("adds its 'complete' source first, and removes only that", function()
        local source = require('storm-mode.complete').SOURCE
        vim.bo[bufnr].complete = '.,w'
        Buffer.set_mode(bufnr)
        assert.are.equal(source .. ',.,w', vim.bo[bufnr].complete)
        vim.bo[bufnr].complete = vim.bo[bufnr].complete .. ',b' -- changed meanwhile
        Buffer.unset_mode(bufnr)
        assert.are.equal('.,w,b', vim.bo[bufnr].complete)
    end)

    it("leaves an o in the user's 'complete' alone", function()
        local source = require('storm-mode.complete').SOURCE
        vim.bo[bufnr].complete = '.,o^5,w'
        Buffer.set_mode(bufnr)
        assert.are.equal(source .. ',.,o^5,w', vim.bo[bufnr].complete)
        Buffer.unset_mode(bufnr)
        assert.are.equal('.,o^5,w', vim.bo[bufnr].complete)
    end)

    it('the complete source waits for autocomplete_min_chars', function()
        finally(function() require('storm-mode').setup({ autocomplete_min_chars = 1 }) end)
        local Complete = require('storm-mode.complete')
        -- "x = core": the word before the cursor is what has been typed of it
        vim.api.nvim_buf_set_lines(bufnr, 0, 1, false, { 'x = core' })
        local function start(fn, col)
            vim.api.nvim_win_set_cursor(0, { 1, col })
            return fn(1, '')
        end
        assert.are.equal(-3, start(Complete.source, 4), 'nothing typed yet: cancelled silently')
        assert.are.equal(4, start(Complete.source, 5), 'from 1 character on by default')
        require('storm-mode').setup({ autocomplete_min_chars = 3 })
        assert.are.equal(-3, start(Complete.source, 6))
        assert.are.equal(4, start(Complete.source, 7))
    end)

    it('does not override a K mapping the user already has', function()
        vim.keymap.set('n', 'K', '<Nop>', { buffer = bufnr })
        Buffer.set_mode(bufnr)
        Buffer.unset_mode(bufnr)
        assert.are.equal('<Nop>', vim.fn.maparg('K', 'n'))
    end)

    it('indents with tabs shown 4 wide by default, restored when unset', function()
        vim.bo[bufnr].tabstop, vim.bo[bufnr].shiftwidth = 8, 8
        Buffer.set_mode(bufnr)
        assert.are.same({ 4, 4 }, { vim.bo[bufnr].tabstop, vim.bo[bufnr].shiftwidth })
        Buffer.unset_mode(bufnr)
        assert.are.same({ 8, 8 }, { vim.bo[bufnr].tabstop, vim.bo[bufnr].shiftwidth })
    end)

    it('lets FileType autocommands of the user override the indent width', function()
        local group = vim.api.nvim_create_augroup('StormTestFileType', { clear = true })
        vim.api.nvim_create_autocmd('FileType', {
            group = group,
            pattern = 'storm',
            callback = function(args) vim.bo[args.buf].shiftwidth = 2 end,
        })
        Buffer.set_mode(bufnr)
        vim.api.nvim_del_augroup_by_id(group)
        assert.are.equal(2, vim.bo[bufnr].shiftwidth)
    end)

    it('leaves the indent settings alone with indent_width = false', function()
        local Config = require('storm-mode.config')
        rawset(Config, 'indent_width', false) -- shadows the configured value
        vim.bo[bufnr].tabstop, vim.bo[bufnr].shiftwidth = 8, 3
        Buffer.set_mode(bufnr)
        rawset(Config, 'indent_width', nil)
        assert.are.same({ 8, 3 }, { vim.bo[bufnr].tabstop, vim.bo[bufnr].shiftwidth })
    end)

    it('sends the cursor position with open', function()
        vim.api.nvim_win_set_cursor(0, { 2, 4 })
        Buffer.set_mode(bufnr)
        local open
        for _, call in ipairs(lsp_send_stub.calls) do
            if call.vals[1][1] == sym 'open' then open = call.vals[1] end
        end
        assert.is_not_nil(open)
        assert.are.equal(#'Int addTwoNumbers(Int lhs, Int rhs) {\n    ', open[5])
    end)

    it('tells Storm where the cursor is only after moving more than 500 characters', function()
        vim.cmd.edit('spec/test_data/big_source.bs')
        local big = vim.api.nvim_get_current_buf()
        finally(function() vim.api.nvim_buf_delete(big, { force = true }) end)
        Buffer.set_mode(big)
        local function moved_to(row)
            lsp_send_stub:clear()
            vim.api.nvim_win_set_cursor(0, { row, 0 })
            vim.api.nvim_exec_autocmds('CursorMoved', { buffer = big })
            return lsp_send_stub.calls[1] and lsp_send_stub.calls[1].vals[1]
        end
        assert.is_nil(moved_to(3), 'a short move')
        local last_row = vim.api.nvim_buf_line_count(big)
        local point = moved_to(last_row)
        local before = vim.api.nvim_buf_get_lines(big, 0, last_row - 1, true)
        local chars = vim.fn.strchars(table.concat(before, '\n') .. '\n') -- Storm counts characters
        assert.are.same({ sym 'point', Buffer.storm_id(big), chars }, point)
        assert.is_nil(moved_to(last_row - 1), 'a short move from there')
    end)

    it('counts an edit as telling Storm where the cursor is, like Storm does', function()
        vim.cmd.edit('spec/test_data/big_source.bs')
        local big = vim.api.nvim_get_current_buf()
        finally(function() vim.api.nvim_buf_delete(big, { force = true }) end)
        Buffer.set_mode(big)
        local last_row = vim.api.nvim_buf_line_count(big)
        local function points_after_moving_to(row)
            lsp_send_stub:clear()
            vim.api.nvim_win_set_cursor(0, { row, 0 })
            vim.api.nvim_exec_autocmds('CursorMoved', { buffer = big })
            local points = vim.tbl_filter(function(c) return c.vals[1][1] == sym 'point' end, lsp_send_stub.calls)
            return #points
        end
        assert.are.equal(1, points_after_moving_to(last_row))
        -- An edit at the start, away from the cursor: Storm now thinks the cursor is there
        vim.api.nvim_buf_set_text(big, 0, 0, 0, 0, { '// ' })
        assert.are.equal(1, points_after_moving_to(last_row - 1), 'a short move tells Storm again')
    end)
end)
