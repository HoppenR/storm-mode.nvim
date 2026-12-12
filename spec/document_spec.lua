---@diagnostic disable: undefined-global, undefined-field, need-check-nil, param-type-mismatch, missing-parameter, duplicate-set-field, missing-fields
-- The server's copy of a document: edits for Storm, and Storm's colors as
-- semantic tokens (without Storm)
local Document = require('storm-mode.document')
local sym = require('storm-mode.protocol').sym

local SOURCE = table.concat(vim.fn.readfile('spec/test_data/small_source.bs'), '\n') .. '\n'
-- Storm's colors for SOURCE: {length, kind or vim.NIL}
local SOURCE_COLORS = {
    { 3, sym 'type-name' },
    { 1, vim.NIL },
    { 13, sym 'fn-name' },
    { 1, vim.NIL },
    { 3, sym 'type-name' },
    { 1, vim.NIL },
    { 3, sym 'var-name' },
    { 2, vim.NIL },
    { 3, sym 'type-name' },
    { 1, vim.NIL },
    { 3, sym 'var-name' },
    { 8, vim.NIL },
    { 6, sym 'keyword' },
    { 1, vim.NIL },
    { 3, sym 'var-name' },
    { 3, vim.NIL },
    { 3, sym 'var-name' },
    { 3, vim.NIL },
}

---The document's tokens as {line, col, length, type}
local function tokens(doc)
    local data, out, line, col = doc:tokens(), {}, 0, 0
    for i = 1, #data, 5 do
        line = line + data[i]
        col = (data[i] == 0 and col or 0) + data[i + 1]
        table.insert(out, { line, col, data[i + 2], Document.TOKEN_TYPES[data[i + 3] + 1] })
    end
    return out
end

local SOURCE_TOKENS = {
    { 0, 0, 3, 'type' },
    { 0, 4, 13, 'function' },
    { 0, 18, 3, 'type' },
    { 0, 22, 3, 'variable' },
    { 0, 27, 3, 'type' },
    { 0, 31, 3, 'variable' },
    { 1, 4, 6, 'keyword' },
    { 1, 11, 3, 'variable' },
    { 1, 17, 3, 'variable' },
}

---Replace line `row` (0-based) of the document's text
local function set_line(doc, row, text)
    local lines = vim.split(doc.text, '\n', { plain = true })
    lines[row + 1] = text
    doc:change(table.concat(lines, '\n'))
end

describe('document colors', function()
    local doc
    before_each(function() doc = Document.new(SOURCE) end)

    it("are Storm's spans as tokens, with standard token types", function()
        doc:color(0, 0, SOURCE_COLORS)
        assert.are.same(SOURCE_TOKENS, tokens(doc))
        assert.is_true(doc:up_to_date())
    end)

    it('uncolored spans remove old colors, but not touching neighbours', function()
        doc:color(0, 0, SOURCE_COLORS)
        -- Recolor from character 4: "addTwoNumbers" is no longer a function name
        doc:color(0, 4, { { 13, vim.NIL } })
        local t = tokens(doc)
        assert.are.same({ 0, 0, 3, 'type' }, t[1], '"Int" before the span is kept')
        assert.are.same({ 0, 18, 3, 'type' }, t[2], '"Int" after the span is kept')
        assert.are.equal(#SOURCE_TOKENS - 1, #t)
    end)

    it('text typed next to a token is not colored like it', function()
        doc:color(0, 0, SOURCE_COLORS)
        set_line(doc, 0, 'XInt addTwoNumbers(Int lhs, Int rhs) {') -- before "Int"
        set_line(doc, 0, 'XIntY addTwoNumbers(Int lhs, Int rhs) {') -- after "Int"
        assert.are.same({ 0, 1, 3, 'type' }, tokens(doc)[1])
        assert.is_false(doc:up_to_date(), 'Storm has not colored the change yet')
    end)

    it("a deletion inside a token keeps its color (Storm sends none if its kind didn't change)", function()
        doc:color(0, 0, SOURCE_COLORS)
        local before = tokens(doc)[2] -- addTwoNumbers
        set_line(doc, 0, 'Int addNumbers(Int lhs, Int rhs) {')
        assert.are.same({ before[1], before[2], before[3] - 3, before[4] }, tokens(doc)[2], 'one token, shorter')
        set_line(doc, 0, 'Int addXNumbers(Int lhs, Int rhs) {')
        assert.are.same({ 0, 4, 3, before[4] }, tokens(doc)[2], 'typed text: uncolored until Storm colors it')
    end)

    it('takes later color messages for the same edit', function()
        -- Storm first sends an uncolored update, then the real colors
        doc:color(0, 0, { { 62, vim.NIL } })
        assert.are.same({}, tokens(doc))
        doc:color(0, 0, SOURCE_COLORS)
        assert.are.same(SOURCE_TOKENS, tokens(doc))
    end)

    it('maps colors for an older text through the edits since', function()
        doc:change('// new\n' .. SOURCE) -- 7 characters before everything
        doc:flush()
        -- Colors Storm computed before the edit
        doc:color(0, 0, SOURCE_COLORS)
        assert.are.same({ 1, 0, 3, 'type' }, tokens(doc)[1], 'moved down a line')
        assert.is_false(doc:up_to_date())
        doc:color(1, 0, { { 7, sym 'comment' } })
        assert.are.same({ 0, 0, 6, 'comment' }, tokens(doc)[1], 'the newline is not part of a token')
        assert.is_true(doc:up_to_date())
    end)

    it('drops colors that start in text an edit replaced', function()
        set_line(doc, 0, 'X Numbers(Int lhs, Int rhs) {') -- replaces "Int addTwo"
        doc:flush()
        doc:color(0, 0, SOURCE_COLORS)
        local types = vim.tbl_map(function(t) return t[4] end, tokens(doc))
        assert.is_false(vim.tbl_contains(types, 'function'))
        assert.are.same({ 0, 10, 3, 'type' }, tokens(doc)[1], 'the "Int" after it moved')
    end)

    it('splits a token over lines into one per line', function()
        doc = Document.new('/* a\n   b */ x\n')
        doc:color(0, 0, { { 11, sym 'comment' } })
        assert.are.same({ { 0, 0, 4, 'comment' }, { 1, 0, 6, 'comment' } }, tokens(doc))
    end)

    it('counts characters, not bytes', function()
        doc = Document.new('// åäö 😀\nInt x;\n')
        doc:color(0, 0, { { 8, sym 'comment' }, { 1, vim.NIL }, { 3, sym 'type-name' } })
        assert.are.same({ { 0, 0, 8, 'comment' }, { 1, 0, 3, 'type' } }, tokens(doc))
    end)
end)

describe('document edits for Storm', function()
    it('touching changes (typing) become one edit', function()
        local doc = Document.new('x\n')
        for _, text in ipairs({ 'cx\n', 'cox\n', 'corx\n', 'corex\n' }) do
            doc:change(text)
        end
        assert.are.same({ { 1, 0, 0, 'core' } }, doc:flush())
    end)

    it('a change that is undone before the flush sends nothing, and keeps the colors', function()
        local doc = Document.new(SOURCE)
        doc:color(0, 0, SOURCE_COLORS)
        doc:change('\n') -- delete everything
        doc:change(SOURCE) -- and undo
        assert.are.same({}, doc:flush())
        assert.are.equal(0, doc.edit_id)
        assert.are.same(SOURCE_TOKENS, tokens(doc), 'Storm would not color the text again')
    end)

    it("doesn't split characters that share their first bytes", function()
        local doc = Document.new('é\n') -- U+00E9 and U+00E8 differ in their last byte
        doc:change('è\n')
        assert.are.same({ { 1, 0, 1, 'è' } }, doc:flush())
    end)
end)
