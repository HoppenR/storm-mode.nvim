---@diagnostic disable: undefined-global, undefined-field, need-check-nil, param-type-mismatch
-- Signature help (textDocument/signatureHelp, i_CTRL-S)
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

    it('gives each overload that is a function, with its parameters, without this', function()
        local returns = { { '->', 'core.Int' } } -- functions have a return type note
        local docs = {
            { 'clamp', { { 'v', 'core.Int' }, { 'min', 'core.Int' }, { 'max', 'core.Int' } }, returns },
            { 'toS', { { 'this', 'core.Str' }, { 'buf', 'core.StrBuf' } }, returns },
            { 'greet', vim.NIL, { { '->', 'void' } } }, -- no parameters
            { 'core.Str', vim.NIL, { { 'extends', 'core.Object' } } }, -- a type
        }
        local signatures = Signature.signatures(docs)
        assert.are.same(
            { 'clamp(core.Int v, core.Int min, core.Int max)', 'toS(core.StrBuf buf)', 'greet()' },
            vim.tbl_map(function(s) return s.label end, signatures)
        )
        local min = signatures[1].parameters[2].label -- byte offsets in the label
        assert.are.equal('core.Int min', signatures[1].label:sub(min[1] + 1, min[2]))
        assert.are.same({}, signatures[3].parameters)
    end)

    it('makes the first overload with enough parameters active', function()
        local returns = { { '->', 'void' } }
        local docs = {
            { 'f', { { 'a', 'core.Int' } }, returns },
            { 'f', { { 'a', 'core.Int' }, { 'b', 'core.Int' } }, returns },
        }
        local help = Signature.help('f(1, ', function() return docs end)
        assert.are.same({ 1, 1 }, { help.activeSignature, help.activeParameter })
        assert.is_nil(Signature.help('x = 1', function() return docs end), 'not in a call')
    end)

    describe('with Storm', function()
        local main

        setup(function()
            StormTest.settings({ include = { { path = 'spec/test_data/names', package = 'names' } } })
            vim.cmd.edit('spec/test_data/names/main.bs')
            main = vim.api.nvim_get_current_buf()
            StormTest.start()
        end)

        teardown(function()
            StormTest.stop()
            wait(function() return not Lsp.is_running() end)
            vim.api.nvim_buf_delete(main, { force = true })
            StormTest.settings({ include = {} })
        end)

        ---Signature help with the cursor on column `col` of line `row` (1-based)
        local function help(row, col) return StormTest.request(main, 'textDocument/signatureHelp', row - 1, col) end

        ---The active parameter's text in the active signature
        local function active(result)
            local signature = result.signatures[result.activeSignature + 1]
            local range = signature.parameters[result.activeParameter + 1].label
            return signature.label:sub(range[1] + 1, range[2])
        end

        it('gives the signatures of a function from a used package', function()
            -- 7: "\tprint(shout(u.toS));", the cursor just inside shout(
            local result = help(7, 13)
            assert.are.same({ 'shout(core.Str text)' }, vim.tbl_map(function(s) return s.label end, result.signatures))
            assert.are.equal('core.Str text', active(result))
        end)

        it('follows the argument being typed, in each overload', function()
            local line = '\tcore.clamp(1, 2);'
            vim.api.nvim_buf_set_lines(main, 13, 13, false, { line })
            finally(function() vim.api.nvim_buf_set_lines(main, 13, 14, false, {}) end)
            local first = help(14, line:find(',', 1, true) - 1)
            assert.are.equal(7, #first.signatures)
            assert.are.equal('core.Byte v', active(first))
            assert.are.equal('core.Byte min', active(help(14, line:find('2', 1, true) - 1)))
            assert.is_nil(help(14, line:find(';', 1, true) - 1), 'after the )')
        end)

        it('gives functions without parameters', function()
            vim.api.nvim_buf_set_lines(main, 13, 13, false, { '\tgreetAll();' })
            finally(function() vim.api.nvim_buf_set_lines(main, 13, 14, false, {}) end)
            assert.are.equal('greetAll()', help(14, #'\tgreetAll(').signatures[1].label)
        end)

        it(
            "is Neovim's i_CTRL-S",
            function() assert.are.equal('vim.lsp.buf.signature_help()', vim.fn.maparg('<C-S>', 'i', false, true).desc) end
        )
    end)
end)
