---@diagnostic disable: undefined-global, undefined-field, duplicate-set-field, param-type-mismatch
-- Looking up names as a Basic Storm file sees them (`use` statements), with a
-- stand-in for Storm
local Names = require('storm-mode.names')

---A stand-in for Storm: `names(query)` answers complete-name, `docs(name)`
---answers documentation. Records what was asked.
---@param names? fun(query: string): string[]
---@param docs? fun(name: string): any[]
---@return storm-mode.names.ask ask
---@return string[] queries complete-name queries
---@return string[] looked_up documentation queries
local function storm(names, docs)
    local queries, looked_up = {}, {}
    local function ask(message)
        local header, arg = tostring(message[1]), message[2]
        if header == 'complete-name' then
            table.insert(queries, arg)
            return names and names(arg) or {}
        elseif header == 'documentation' then
            table.insert(looked_up, arg)
            local found = docs and docs(arg) or {}
            return { #found > 0 and found or vim.NIL }
        end
    end
    return ask, queries, looked_up
end

describe('names', function()
    local bufnr

    before_each(function()
        bufnr = vim.api.nvim_create_buf(true, false)
        vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, {
            'use core:io;',
            'use names.util;',
            '  use lang:bs ;',
            'use core:io;',
            'void f() { use(1); }',
        })
    end)

    after_each(function() vim.api.nvim_buf_delete(bufnr, { force = true }) end)

    it(
        'reads the use statements as package prefixes',
        function() assert.are.same({ 'core.io.', 'names.util.', 'lang.bs.' }, Names.use_prefixes(bufnr)) end
    )

    it('tells qualified names apart', function()
        assert.is_true(Names.is_qualified('core.Str'))
        assert.is_false(Names.is_qualified('Str'))
        assert.is_false(Names.is_qualified('print(core.Str)'), 'dots in parameter types')
        assert.is_true(Names.is_qualified('core.print(core.Str)'))
    end)

    it("leaves out Storm's anonymous names (@ 0), which can't be typed, and sorts", function()
        local ask = storm(function() return { 'core.Str.size()', '@ 0', 'core.Str', 'demo.@ 12', '@ 3(core.Int)' } end)
        assert.are.same({ 'core.Str', 'core.Str.size()' }, Names.names('x', '/ctx', ask))
    end)

    it('completes unqualified names in the used packages too, as they are written', function()
        local ask, queries = storm(
            function(query)
                return ({
                    Ur = { 'UrlandiaFunc' },
                    ['core.io.Ur'] = { 'core.io.Url', 'core.io.UrlError' },
                })[query] or {}
            end
        )
        assert.are.same({ 'Url', 'UrlError', 'UrlandiaFunc' }, Names.complete('Ur', Names.scope(bufnr), ask))
        assert.are.same({ 'Ur', 'core.io.Ur', 'names.util.Ur', 'lang.bs.Ur' }, queries)
    end)

    it('asks once for a qualified name', function()
        local ask, queries = storm(function() return { 'core.io.Url' } end)
        assert.are.same({ 'core.io.Url' }, Names.complete('core.io.Ur', Names.scope(bufnr), ask))
        assert.are.same({ 'core.io.Ur' }, queries)
    end)

    it('finds functions that are only resolved with their parameters through completion', function()
        local ask, _, looked_up = storm(
            function(query) return query == 'print' and { 'print(core.Str)', 'printAll(core.Str)' } or {} end,
            function(name)
                if name == 'print(core.Str)' then return { { 'print', {}, {}, 'public', '', vim.NIL, {} } } end
                return {}
            end
        )
        local docs = Names.docs('print', { context = '/ctx', prefixes = {} }, ask)
        assert.are.equal(1, #docs)
        assert.are.same({ 'print', 'print(core.Str)' }, looked_up, 'only exact matches, not printAll')
    end)

    it('looks up reference parameters without their & (Storm completes them with it)', function()
        local ask, _, looked_up = storm(
            function(query) return query == 'toS' and { 'toS(core.lang.Value&)' } or {} end,
            function(name)
                if name == 'toS(core.lang.Value)' then return { { 'toS', {}, {}, 'public', '', vim.NIL, {} } } end
                return {}
            end
        )
        assert.are.equal(1, #Names.docs('toS', { context = '/ctx', prefixes = {} }, ask))
        Names.documentation('-=(core.Duration&, core.Duration)', '/ctx', ask)
        Names.documentation('&=(core.Int&, core.Int)', '/ctx', ask)
        assert.are.same({
            'toS',
            'toS(core.lang.Value)',
            '-=(core.Duration, core.Duration)',
            '&=(core.Int, core.Int)', -- an operator keeps its &
        }, looked_up)
    end)

    it('merges the documentation found with each used package', function()
        local ask = storm(nil, function(name)
            if name == 'Url' or name == 'core.io.Url' then return { { name, {}, {}, 'public', '', vim.NIL, {} } } end
            return {}
        end)
        local docs = Names.docs('Url', { context = '/ctx', prefixes = Names.use_prefixes(bufnr) }, ask)
        assert.are.same({ 'Url', 'core.io.Url' }, vim.tbl_map(function(d) return d[1] end, docs))
    end)

    it("uses Basic Storm's notation in .bs files", function()
        assert.is_false(Names.basic_storm(bufnr))
        vim.api.nvim_buf_set_name(bufnr, vim.fn.tempname() .. '.bs')
        assert.is_true(Names.basic_storm(bufnr))
        assert.are.equal('core.io.Url', Names.to_storm('core:io:Url'))
    end)

    it('asks Storm for core:io:U as core.io.U and answers as typed', function()
        local ask, queries = storm(
            function(query)
                return ({
                    ['core.io.U'] = { 'core.io.Url', 'core.io.UrlError' },
                    ['core.io.Url.pa'] = { 'core.io.Url.parent(core.io.Url)' },
                })[query] or {}
            end
        )
        assert.are.same({ 'core:io:Url', 'core:io:UrlError' }, Names.complete('core:io:U', Names.scope(bufnr), ask))
        assert.are.same(
            { 'core:io:Url.parent(core.io.Url)' },
            Names.complete('core:io:Url.pa', Names.scope(bufnr), ask)
        )
        assert.are.same({ 'core.io.U', 'core.io.Url.pa' }, queries)
    end)

    it('offers the members every object has when nothing else matches x.y', function()
        local ask = storm(function(query)
            if query ~= 'core.Object.to' then return {} end
            return {
                'core.Object.__init(core.Object)',
                'core.Object.toS(core.Object)',
                'core.Object.toS(core.Object, core.StrBuf)',
            }
        end)
        assert.are.same({ 'u.toS()', 'u.toS(core.StrBuf)' }, Names.complete('u.to', Names.scope(bufnr), ask))
        assert.are.same({}, Names.complete('to', Names.scope(bufnr), ask), 'only after a dot')
    end)

    it("reads the REPL's use commands", function()
        vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'bs> use layout', '=> <void>' })
        assert.are.same({ 'layout.' }, Names.use_prefixes(bufnr))
    end)
end)
