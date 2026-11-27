---@diagnostic disable: undefined-global, undefined-field, duplicate-set-field, param-type-mismatch
-- Looking up names as a Basic Storm file sees them (`use` statements), without Storm
local Complete = require('storm-mode.complete')
local Names = require('storm-mode.names')

describe('names', function()
    local bufnr, orig_names, orig_doc

    before_each(function()
        bufnr = vim.api.nvim_create_buf(true, false)
        vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, {
            'use core:io;',
            'use names.util;',
            '  use lang:bs ;',
            'use core:io;',
            'void f() { use(1); }',
        })
        orig_names, orig_doc = Complete.names, Names.documentation
    end)

    after_each(function()
        Complete.names, Names.documentation = orig_names, orig_doc
        vim.api.nvim_buf_delete(bufnr, { force = true })
    end)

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

    it('completes unqualified names in the used packages too, as they are written', function()
        local queries = {}
        Complete.names = function(query)
            table.insert(queries, query)
            return ({
                Ur = { 'UrlandiaFunc' },
                ['core.io.Ur'] = { 'core.io.Url', 'core.io.UrlError' },
            })[query] or {}
        end
        assert.are.same({ 'Url', 'UrlError', 'UrlandiaFunc' }, Names.complete('Ur', bufnr))
        assert.are.same({ 'Ur', 'core.io.Ur', 'names.util.Ur', 'lang.bs.Ur' }, queries)
    end)

    it('asks once for a qualified name', function()
        local queries = {}
        Complete.names = function(query)
            table.insert(queries, query)
            return { 'core.io.Url' }
        end
        assert.are.same({ 'core.io.Url' }, Names.complete('core.io.Ur', bufnr))
        assert.are.same({ 'core.io.Ur' }, queries)
    end)

    it('finds functions that are only resolved with their parameters through completion', function()
        local looked_up = {}
        Names.documentation = function(name)
            table.insert(looked_up, name)
            if name == 'print(core.Str)' then return { { 'print', {}, {}, 'public', '', vim.NIL, {} } } end
            return {}
        end
        Complete.names = function(query) return query == 'print' and { 'print(core.Str)', 'printAll(core.Str)' } or {} end
        local docs = Names.docs('print', '/ctx')
        assert.are.equal(1, #docs)
        assert.are.same({ 'print', 'print(core.Str)' }, looked_up, 'only exact matches, not printAll')
    end)

    it('merges the documentation found with each used package', function()
        Names.documentation = function(name)
            if name == 'Url' or name == 'core.io.Url' then return { { name, {}, {}, 'public', '', vim.NIL, {} } } end
            return {}
        end
        Complete.names = function() return {} end
        local docs = Names.docs('Url', '/ctx', Names.use_prefixes(bufnr))
        assert.are.same({ 'Url', 'core.io.Url' }, vim.tbl_map(function(d) return d[1] end, docs))
    end)

    it("uses Basic Storm's notation in .bs files", function()
        assert.is_false(Names.basic_storm(bufnr))
        vim.api.nvim_buf_set_name(bufnr, vim.fn.tempname() .. '.bs')
        assert.is_true(Names.basic_storm(bufnr))
        assert.are.equal('core.io.Url', Names.to_storm('core:io:Url'))
    end)

    it('asks Storm for core:io:U as core.io.U and answers as typed', function()
        local queries = {}
        Complete.names = function(query)
            table.insert(queries, query)
            return ({
                ['core.io.U'] = { 'core.io.Url', 'core.io.UrlError' },
                ['core.io.Url.pa'] = { 'core.io.Url.parent(core.io.Url)' },
            })[query] or {}
        end
        assert.are.same({ 'core:io:Url', 'core:io:UrlError' }, Names.complete('core:io:U', bufnr))
        assert.are.same({ 'core:io:Url.parent(core.io.Url)' }, Names.complete('core:io:Url.pa', bufnr))
        assert.are.same({ 'core.io.U', 'core.io.Url.pa' }, queries)
    end)

    it('offers the members every object has when nothing else matches x.y', function()
        Complete.names = function(query)
            if query ~= 'core.Object.to' then return {} end
            return {
                'core.Object.__init(core.Object)',
                'core.Object.toS(core.Object)',
                'core.Object.toS(core.Object, core.StrBuf)',
            }
        end
        assert.are.same({ 'u.toS()', 'u.toS(core.StrBuf)' }, Names.complete('u.to', bufnr))
        assert.are.same({}, Names.complete('to', bufnr), 'only after a dot')
    end)

    it("reads the REPL's use commands", function()
        vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'bs> use layout', '=> <void>' })
        assert.are.same({ 'layout.' }, Names.use_prefixes(bufnr))
    end)
end)
