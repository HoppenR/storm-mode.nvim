---@diagnostic disable: undefined-global, undefined-field, need-check-nil, param-type-mismatch, missing-parameter, duplicate-set-field, missing-fields
-- Completion of names with Storm (also :Storm doc <Tab>), the completion
-- items for functions, and their documentation (completionItem/resolve)
local Complete = require('storm-mode.complete')
local Lsp = require('storm-mode.lsp')
local sym = require('storm-mode.protocol').sym

describe('name completion', function()
    local bufnr

    setup(function()
        vim.cmd.edit('spec/test_data/small_source.bs')
        bufnr = vim.api.nvim_get_current_buf()
        StormTest.start()
    end)

    teardown(function()
        StormTest.stop()
        vim.wait(3000, function() return not Lsp.is_running() end)
        vim.api.nvim_buf_delete(bufnr, { force = true })
    end)

    it('asks Storm for names', function()
        local scope = require('storm-mode.names').scope(bufnr)
        local names = Lsp.request_sync(bufnr, 'storm/complete', { query = 'core.St', scope = scope }, 5000)
        assert.is_true(vim.tbl_contains(names, 'core.Str'))
        assert.is_true(vim.tbl_contains(names, 'core.StrBuf'))
    end)

    it('completes unqualified names from the packages the file uses', function()
        vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'use core:io;', '' })
        local words = vim.tbl_map(function(item) return item.textEdit.newText end, StormTest.completion(bufnr, 'Ur'))
        assert.is_true(vim.tbl_contains(words, 'Url'), vim.inspect(words))
    end)

    it('shows the last part of each name in the menu, and inserts the whole name', function()
        local function item(base, word)
            return vim.iter(StormTest.completion(bufnr, base)):find(function(i) return i.textEdit.newText == word end)
        end
        local str = item('core.St', 'core.Str')
        assert.are.equal('Str', str.label)
        assert.are.equal('core.Str', str.filterText, 'vim.lsp matches it with all the range replaces')
        assert.are.equal(0, str.textEdit.range.start.character, 'the whole name is replaced')
        assert.are.equal('toS(…)', item('s.to', 's.toS').label, 'members every object have, with overloads')
    end)

    it('groups overloads into one item', function()
        local items = StormTest.completion(bufnr, 'cla')
        local clamp = vim.tbl_filter(function(item) return item.filterText == 'clamp' end, items)
        assert.are.equal(1, #clamp)
        assert.are.equal('clamp(…)', clamp[1].label)
        assert.matches('clamp%(core%.Int, core%.Int, core%.Int%)', table.concat(clamp[1].data.signatures, '\n'))
    end)

    it('completes :Storm doc names, keeping text before the last word', function()
        assert.is_true(vim.tbl_contains(Complete.complete_cmdline('core.St', 'core.St'), 'core.Str'))
        -- Typed "clamp(core.Int, co": only the text after the last space is replaced
        local names = Complete.complete_cmdline('core.Int, core.Int)', 'clamp(core.Int, core.Int, core.Int)')
        assert.are.same({ 'core.Int, core.Int)' }, names)
    end)

    it('completes :Storm doc names from the packages the file uses', function()
        vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'use core:io;', '' })
        local names = Complete.complete_cmdline('Ur', 'Ur')
        assert.is_true(vim.tbl_contains(names, 'Url'), vim.inspect(names))
    end)

    it('resolve with one lookup, also for a template, and the next resolve still works', function()
        vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { '' }) -- no `use`: no prefixed lookups
        local items = StormTest.completion(bufnr, 'A')
        local function item(word)
            return vim.iter(items):find(function(i) return i.filterText == word end)
        end
        local Server = require('storm-mode.server')
        local asked = 0
        Server.trace = function(message)
            if message[1] == sym 'documentation' then asked = asked + 1 end
        end
        finally(function() Server.trace = nil end)
        local client = Lsp.client(bufnr)
        -- Storm lists every instance of Array, some of which it can't look up
        assert.is_true(#item('Array').data.signatures > 1)
        assert.is_not_nil(client:request_sync('completionItem/resolve', item('Array'), 5000, bufnr))
        assert.are.equal(1, asked, 'only the first overload')
        local resolved = client:request_sync('completionItem/resolve', item('AbstractFnCalled'), 5000, bufnr)
        assert.matches('AbstractFnCalled', resolved.result.documentation.value)
    end)

    it('stops asking Storm for a completion vim.lsp cancelled (as it does while typing)', function()
        -- Completing Ur asks Storm once, then once per used package
        vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'use core:io;', 'use core:lang;', 'use lang:bs;', 'Ur' })
        local Server = require('storm-mode.server')
        local asked = 0
        Server.trace = function(message)
            if message[1] == sym 'complete-name' then asked = asked + 1 end
        end
        finally(function() Server.trace = nil end)
        local client = Lsp.client(bufnr)
        local params = { textDocument = { uri = vim.uri_from_bufnr(bufnr) }, position = { line = 3, character = 2 } }
        local _, id = client:request('textDocument/completion', params, function() end, bufnr)
        client:cancel_request(id)
        -- Storm answers in order: after a later request, the completion was resumed
        StormTest.storm_text(bufnr)
        assert.are.equal(1, asked, 'only what it had sent before the cancellation')
        asked = 0
        StormTest.completion(bufnr, 'Ur')
        assert.are.equal(4, asked, 'uncancelled: once, and once per used package')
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

describe('completion items for functions', function()
    local main

    setup(function()
        StormTest.settings({ include = { { path = 'spec/test_data/names', package = 'names' } } })
        vim.cmd.edit('spec/test_data/names/main.bs')
        main = vim.api.nvim_get_current_buf()
        StormTest.start()
    end)

    teardown(function()
        StormTest.stop()
        vim.api.nvim_buf_delete(main, { force = true })
        StormTest.settings({ include = {} })
    end)

    it('resolve to the documentation of the first overload (completionItem/resolve), the signatures if none', function()
        local shout = StormTest.completion(main, 'shou')[1]
        assert.is_nil(shout.documentation, 'vim.lsp resolves only items without it')
        local client = Lsp.client(main)
        local resolved = client:request_sync('completionItem/resolve', shout, StormTest.TIMEOUT_MS, main).result
        assert.matches('shout%(core%.Str', resolved.documentation.value)
        local unknown = vim.tbl_extend('force', shout, { data = { uri = shout.data.uri, signatures = { 'nosuch()' } } })
        resolved = client:request_sync('completionItem/resolve', unknown, StormTest.TIMEOUT_MS, main).result
        assert.are.equal('nosuch()', resolved.documentation.value)
    end)

    it('insert just the name unless every overload takes parameters (Basic Storm calls it without)', function()
        local range = { start = { line = 0, character = 0 }, ['end'] = { line = 0, character = 0 } }
        local function insert(names)
            local item = Complete.item(Complete.choices(names)[1], range, 'file:///x.bs')
            return { item.textEdit.newText, item.insertTextFormat }
        end
        local snippet = vim.lsp.protocol.InsertTextFormat.Snippet
        assert.are.same({ 'x.size' }, insert({ 'x.size()' }), 'none takes parameters')
        assert.are.same({ 'x.toS' }, insert({ 'x.toS()', 'x.toS(core.StrBuf)' }), 'some do')
        assert.are.same({ 'example' }, insert({ 'example', 'example(core.Nat)' }), 'a free one is listed without ()')
        assert.are.same({ 'shout($0)', snippet }, insert({ 'shout(core.Str)' }), 'every one does')
    end)

    it('are snippets with the cursor inside () if they take parameters, plain names if not', function()
        local shout = StormTest.completion(main, 'shou')[1]
        assert.are.equal(vim.lsp.protocol.CompletionItemKind.Function, shout.kind)
        assert.are.equal(vim.lsp.protocol.InsertTextFormat.Snippet, shout.insertTextFormat)
        assert.are.equal('shout($0)', shout.textEdit.newText)
        -- toS() also has a toS(StrBuf) overload: not all take parameters
        local tos = StormTest.completion(main, 'u.to')[1]
        assert.are.same({ 'u.toS' }, { tos.textEdit.newText, tos.insertTextFormat }, 'members every object has')
        -- Storm completes a function without parameters like any other name
        local greet = StormTest.completion(main, 'greetA')[1]
        assert.are.equal('greetAll', greet.textEdit.newText)
        assert.is_nil(greet.insertTextFormat)
    end)

    it("use Basic Storm's notation (core:io:Url)", function()
        local words = vim.tbl_map(
            function(item) return item.textEdit.newText end,
            StormTest.completion(main, 'core:io:U')
        )
        assert.is_true(vim.tbl_contains(words, 'core:io:Url'), vim.inspect(words))
        vim.api.nvim_buf_set_lines(main, 13, 13, false, { '\tcore:io:Url u;' })
        finally(function() vim.api.nvim_buf_set_lines(main, 13, 14, false, {}) end)
        vim.api.nvim_win_set_cursor(0, { 14, #'\tcore:io:U' })
        assert.are.equal('core.io.Url', Complete.name_at_cursor(), "for K and gd, in Storm's notation")
    end)
end)
