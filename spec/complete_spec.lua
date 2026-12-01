---@diagnostic disable: undefined-global, undefined-field, need-check-nil, param-type-mismatch, missing-parameter, duplicate-set-field, missing-fields
local Complete = require('storm-mode.complete')
local Lsp = require('storm-mode.lsp')

describe('name completion', function()
    local bufnr

    setup(function()
        vim.cmd.edit('spec/test_data/small_source.bs')
        bufnr = vim.api.nvim_get_current_buf()
        vim.cmd.Storm('start')
    end)

    teardown(function()
        vim.cmd.Storm('quit')
        vim.wait(3000, function() return not Lsp.is_running() end)
        vim.api.nvim_buf_delete(bufnr, { force = true })
    end)

    it('asks Storm for names', function()
        local names = Complete.names('core.St')
        assert.is_true(vim.tbl_contains(names, 'core.Str'))
        assert.is_true(vim.tbl_contains(names, 'core.StrBuf'))
    end)

    it("leaves out Storm's anonymous names (@ 0), which can't be typed", function()
        local request_sync = Lsp.request_sync
        Lsp.request_sync = function() return { 'core.Str', '@ 0', 'demo.@ 12', '@ 3(core.Int)', 'core.Str.size()' } end
        local ok, names = pcall(Complete.names, 'x')
        Lsp.request_sync = request_sync
        assert.is_true(ok, names)
        assert.are.same({ 'core.Str', 'core.Str.size()' }, names)
    end)

    it('completes unqualified names from the packages the file uses', function()
        vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'use core:io;', '' })
        local words = vim.tbl_map(function(item) return item.word end, Complete.items('Ur', bufnr))
        assert.is_true(vim.tbl_contains(words, 'Url'), vim.inspect(words))
    end)

    it("the 'complete' source gives Storm names (for 'autocomplete' and <C-n>)", function()
        vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'x = core.St' })
        vim.api.nvim_win_set_cursor(0, { 1, #'x = core.S' }) -- on the t: "core.S" before it
        assert.are.equal(#'x = ', Complete.source(1, ''))
        -- The source gives up after 200 ms: warm Storm up
        Complete.names('core.St')
        local words = vim.tbl_map(function(item) return item.word end, Complete.source(0, 'core.St'))
        assert.is_true(vim.tbl_contains(words, 'core.Str'))
    end)

    it('shows the last part of each name in the menu, and inserts the whole name', function()
        local function item(base, word)
            return vim.iter(Complete.items(base, bufnr)):find(function(i) return i.word == word end)
        end
        assert.are.equal('Str', item('core.St', 'core.Str').abbr)
        assert.are.equal('toS(…)', item('s.to', 's.toS').abbr, 'members every object have, with overloads')
    end)

    it('groups overloads into one item', function()
        local items = Complete.items('', bufnr)
        local clamp = vim.tbl_filter(function(item) return item.word == 'clamp' end, items)
        assert.are.equal(1, #clamp)
        assert.are.equal('clamp(…)', clamp[1].abbr)
        assert.matches('clamp%(core%.Int, core%.Int, core%.Int%)', clamp[1].info)
    end)

    it('<C-n> completes Storm names in a storm-mode buffer', function()
        vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { '' })
        vim.api.nvim_win_set_cursor(0, { 1, 0 })
        Complete.names('core.StrB') -- warm up for the source's timeout
        vim.api.nvim_feedkeys(vim.keycode('icore.StrB<C-n><Esc>'), 'tx', false)
        assert.are.equal('core.StrBuf', vim.api.nvim_buf_get_lines(bufnr, 0, 1, false)[1])
        vim.cmd('silent! undo')
    end)

    it('completes :Storm doc names, keeping text before the last word', function()
        assert.is_true(vim.tbl_contains(Complete.complete_cmdline('core.St', 'core.St'), 'core.Str'))
        -- Typed "clamp(core.Int, co": only the text after the last space is replaced
        local names = Complete.complete_cmdline('core.Int, core.Int)', 'clamp(core.Int, core.Int, core.Int)')
        assert.are.same({ 'core.Int, core.Int)' }, names)
    end)

    it('finds the name under the cursor including dots', function()
        vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'foo(core.Str.size);' })
        vim.api.nvim_win_set_cursor(0, { 1, 9 })
        assert.are.equal('core.Str.size', Complete.name_at_cursor())
        vim.api.nvim_win_set_cursor(0, { 1, 3 })
        assert.is_nil(Complete.name_at_cursor())
        vim.cmd('silent! undo')
    end)
end)

describe('accepting a completion with <C-y>', function()
    local main

    setup(function()
        require('storm-mode').setup({ include = { { path = 'spec/test_data/names', package = 'names' } } })
        vim.cmd.edit('spec/test_data/names/main.bs')
        main = vim.api.nvim_get_current_buf()
        vim.cmd.Storm('start')
    end)

    teardown(function()
        vim.cmd.Storm('quit')
        vim.wait(3000, function() return not Lsp.is_running() end)
        vim.api.nvim_buf_delete(main, { force = true })
        require('storm-mode').setup({ include = {} })
    end)

    -- Headless, a typed <C-y> inserts the character above: call the handler directly

    ---Accept `item` with the cursor on column `col` of `line` (inserted after
    ---line 13); return the line and the cursor column after the handler
    local function accept(line, col, item, reason)
        vim.api.nvim_buf_set_lines(main, 13, 13, false, { line })
        vim.api.nvim_win_set_cursor(0, { 14, col })
        Complete.on_complete_done(item, reason or 'accept')
        local result = vim.api.nvim_buf_get_lines(main, 13, 14, false)[1]
        local cursor = vim.api.nvim_win_get_cursor(0)[2]
        vim.api.nvim_buf_set_lines(main, 13, 14, false, {})
        return result, cursor
    end

    it('marks functions in the completion items', function()
        local items = Complete.items('shou', main)
        assert.are.equal('f', items[1].kind)
        assert.are.same({ fn = true, params = true }, items[1].user_data.storm)
        -- Storm completes a function without parameters like any other name
        assert.are.same({}, Complete.items('greetA', main)[1].user_data.storm)
        -- toS() also has a toS(StrBuf) overload: the cursor goes after the ()
        local tos = Complete.items('u.to', main)[1]
        assert.are.equal('u.toS', tos.word, 'members every object has')
        assert.are.same({ fn = true, params = false }, tos.user_data.storm)
    end)

    it("completes and looks up names in Basic Storm's notation (core:io:Url)", function()
        local words = vim.tbl_map(function(item) return item.word end, Complete.items('core:io:U', main))
        assert.is_true(vim.tbl_contains(words, 'core:io:Url'), vim.inspect(words))
        vim.api.nvim_buf_set_lines(main, 13, 13, false, { '\tcore:io:Url u;' })
        finally(function() vim.api.nvim_buf_set_lines(main, 13, 14, false, {}) end)
        vim.api.nvim_win_set_cursor(0, { 14, #'\tcore:io:U' })
        assert.are.equal('core.io.Url', Complete.name_at_cursor(), "for K and gd, in Storm's notation")
        assert.are.equal(#'\t', Complete.source(1, ''), 'the completed word starts at core:')
    end)

    it('adds () after a function, with the cursor inside if it takes parameters', function()
        local shout = { word = 'shout', user_data = { storm = { fn = true, params = true } } }
        assert.are.same({ '\tshout();', #'\tshout(' }, { accept('\tshout;', #'\tshout', shout) })
        -- Not known from completion: Storm is asked
        local greet = { word = 'greetAll', user_data = { storm = {} } }
        assert.are.same({ '\tgreetAll();', #'\tgreetAll()' }, { accept('\tgreetAll;', #'\tgreetAll', greet) })
    end)

    it('adds nothing for a type, a call that has its ( already, or when cancelled', function()
        local url = { word = 'Url', user_data = { storm = {} } } -- core.io.Url, a type (use core:io)
        assert.are.equal('\tUrl u;', (accept('\tUrl u;', #'\tUrl', url)))
        local shout = { word = 'shout', user_data = { storm = { fn = true, params = true } } }
        assert.are.equal('\tshout(x);', (accept('\tshout(x);', #'\tshout', shout)))
        assert.are.equal('\tshout;', (accept('\tshout;', #'\tshout', shout, 'cancel')))
    end)
end)
