---@diagnostic disable: undefined-global, undefined-field, need-check-nil, param-type-mismatch
-- Signature help (i_CTRL-S)
local Lsp = require('storm-mode.lsp')
local Signature = require('storm-mode.signature')

local function wait(cond, ms) return vim.wait(ms or StormTest.TIMEOUT_MS, cond, 20) end

describe('signature help', function()
    describe('finding the call', function()
        it('finds the innermost unclosed call, the argument the cursor is in and the (', function()
            assert.are.same({ 'shout', 1, 12 }, { Signature.find_call('print(shout(u.toS') })
            assert.are.same({ 'f', 3, 2 }, { Signature.find_call('f(a, g(b, c), ') })
            assert.are.same({ 'core.clamp', 2, 15 }, { Signature.find_call('x = core.clamp(1,\n  2') })
            assert.are.same({ 'core:clamp', 2, 15 }, { Signature.find_call('x = core:clamp(1, ') }, 'Basic Storm')
        end)

        it('skips strings and comments', function()
            assert.are.same({ 'f', 3, 2 }, { Signature.find_call('f(a, "x, (y", ') })
            assert.are.same({ 'f', 2, 2 }, { Signature.find_call('f(a, // x, (\n b') })
            assert.are.same({ 'f', 1, 2 }, { Signature.find_call('f(/* ( , */ a') })
            assert.are.same({ 'f', 2, 2 }, { Signature.find_call('f("\\"(", ') })
        end)

        it('is not in a call after a keyword, in a block or in plain parentheses', function()
            assert.is_nil(Signature.find_call('if (x'))
            assert.is_nil(Signature.find_call('f(a) { g'))
            assert.is_nil(Signature.find_call('x = (a'))
            assert.is_nil(Signature.find_call('f(a)'))
        end)
    end)

    it('shows each overload with the active parameter, without this', function()
        local returns = { { '->', 'core.Int' } } -- functions have a return type note
        local docs = {
            { 'clamp', { { 'v', 'core.Int' }, { 'min', 'core.Int' }, { 'max', 'core.Int' } }, returns },
            { 'toS', { { 'this', 'core.Str' }, { 'buf', 'core.StrBuf' } }, returns },
            { 'greet', vim.NIL, { { '->', 'void' } } }, -- no parameters
            { 'core.Str', vim.NIL, { { 'extends', 'core.Object' } } }, -- a type
        }
        local lines, ranges = Signature.render(docs, 2)
        assert.are.same({ 'clamp(core.Int v, core.Int min, core.Int max)', 'toS(core.StrBuf buf)', 'greet()' }, lines)
        assert.are.same({ { 0, 18, 30 } }, ranges)
        assert.are.equal('core.Int min', lines[1]:sub(19, 30))
    end)

    describe('with Storm', function()
        local main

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
            vim.api.nvim_buf_delete(main, { force = true })
            require('storm-mode').setup({ include = {} })
        end)

        it('shows the signatures of a function from a used package in a float', function()
            -- 7: "\tprint(shout(u.toS));", the cursor just inside shout(
            vim.api.nvim_win_set_cursor(0, { 7, 13 })
            Signature.show()
            local float
            for _, win in ipairs(vim.api.nvim_list_wins()) do
                if vim.api.nvim_win_get_config(win).relative ~= '' then float = win end
            end
            assert.is_not_nil(float, 'a floating window')
            local buf = vim.api.nvim_win_get_buf(float)
            assert.are.same({ 'shout(core.Str text)' }, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
            local marks = vim.api.nvim_buf_get_extmarks(buf, -1, 0, -1, { details = true })
            assert.are.equal('LspSignatureActiveParameter', marks[1][4].hl_group)
            vim.api.nvim_win_close(float, true)
        end)

        ---The highlighted text in each overload of the float
        local function highlighted()
            local buf = vim.api.nvim_win_get_buf(Signature._win())
            local ns = vim.api.nvim_get_namespaces()['storm-mode.signature']
            return vim.tbl_map(function(mark)
                local line = vim.api.nvim_buf_get_lines(buf, mark[2], mark[2] + 1, false)[1]
                return line:sub(mark[3] + 1, mark[4].end_col)
            end, vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true }))
        end

        it('follows the argument being typed, and closes when the cursor leaves the call', function()
            local line = '\tcore.clamp(1, 2);'
            vim.api.nvim_buf_set_lines(main, 13, 13, false, { line })
            finally(function() vim.api.nvim_buf_set_lines(main, 13, 14, false, {}) end)
            local function move_to(text) -- the cursor on `text`, as when typing up to it
                vim.api.nvim_win_set_cursor(0, { 14, line:find(text, 1, true) - 1 })
                vim.api.nvim_exec_autocmds('CursorMovedI', { buffer = main })
            end
            vim.api.nvim_win_set_cursor(0, { 14, line:find(',', 1, true) - 1 })
            Signature.show()
            assert.are.equal('core.Byte v', highlighted()[1])
            assert.are.equal(7, #highlighted(), 'in each overload')
            move_to('2')
            assert.are.equal('core.Byte min', highlighted()[1])
            move_to(';') -- after the )
            assert.is_nil(Signature._win())
        end)

        it('closes when leaving insert mode, and shows functions without parameters', function()
            vim.api.nvim_buf_set_lines(main, 13, 13, false, { '\tgreetAll();' })
            finally(function() vim.api.nvim_buf_set_lines(main, 13, 14, false, {}) end)
            vim.api.nvim_win_set_cursor(0, { 14, #'\tgreetAll(' })
            Signature.show()
            local win = Signature._win()
            assert.are.same({ 'greetAll()' }, vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(win), 0, -1, false))
            vim.api.nvim_exec_autocmds('InsertLeave', { buffer = main })
            assert.is_false(vim.api.nvim_win_is_valid(win))
        end)

        it('says when the cursor is not in a call', function()
            local out = StormTest.record()
            vim.api.nvim_win_set_cursor(0, { 4, 0 })
            Signature.show()
            out.restore()
            assert.matches('not in a function call', out.text())
        end)
    end)
end)
