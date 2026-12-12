-- A document as the server keeps it: its text, the edits sent to Storm, and
-- Storm's colors. Storm and the LSP positions both count codepoints (UTF-32).
local M = {}

---Storm's color kinds and the LSP token types they are sent as
M.KINDS = { 'comment', 'delimiter', 'string', 'constant', 'keyword', 'fn-name', 'var-name', 'type-name' }
M.TOKEN_TYPES = { 'comment', 'operator', 'string', 'number', 'keyword', 'function', 'variable', 'type' }

---@type table<string, integer> kind → index in TOKEN_TYPES, 0-based
local kind_index = {}
for i, kind in ipairs(M.KINDS) do
    kind_index[kind] = i - 1
end

---@class storm-mode.document.span
---@field [1] integer first codepoint
---@field [2] integer end (exclusive)
---@field [3] integer token type, index in TOKEN_TYPES (0-based)

---@class storm-mode.document.edit
---@field id integer
---@field from integer
---@field old integer codepoints replaced
---@field new integer codepoints inserted

---@class storm-mode.document
---@field text string
---@field base? string the text before the pending changes (see flush)
---@field base_spans? storm-mode.document.span[] the colors of `base`
---@field pending? [integer, integer] the range they changed, in the current text
---@field queue [integer, integer, integer, string][] edits waiting to be sent
---@field edit_id integer the last edit sent to Storm (0: open)
---@field colored integer the last edit Storm sent colors for
---@field spans storm-mode.document.span[] colored ranges in the current text, sorted
---@field log storm-mode.document.edit[] edits after `colored`, to map older colors
---@field failed? string[] Storm couldn't open it: the files its errors were in
local Document = {}
Document.__index = Document

---@param text string
---@return storm-mode.document
function M.new(text)
    return setmetatable({ text = text, edit_id = 0, colored = -1, spans = {}, log = {}, queue = {} }, Document)
end

---@param s string
---@return integer
local function cps(s) return vim.str_utfindex(s, 'utf-32', #s, false) end

---Codepoint and byte offset (0-based) of an LSP position, clamped to the text
---@param pos {line: integer, character: integer}
---@return integer codepoint
---@return integer byte
function Document:offset(pos)
    local text = self.text
    local byte = 1
    for _ = 1, pos.line do
        local nl = text:find('\n', byte, true)
        if not nl then
            byte = #text + 1
            break
        end
        byte = nl + 1
    end
    local line_end = text:find('\n', byte, true) or #text + 1
    local line = text:sub(byte, line_end - 1)
    local col = vim.str_byteindex(line, 'utf-32', math.min(pos.character, cps(line)), false)
    local byte0 = byte - 1 + col
    return cps(text:sub(1, byte0)), byte0
end

---The LSP position of a codepoint offset
---@param offset integer
---@return {line: integer, character: integer}
function Document:position(offset)
    local line, at = 0, 0
    for text in (self.text .. '\n'):gmatch('(.-)\n') do
        local len = cps(text)
        if offset <= at + len then return { line = line, character = offset - at } end
        at = at + len + 1
        line = line + 1
    end
    return { line = math.max(line - 1, 0), character = 0 }
end

---The text of a line (0-based), without its newline
---@param line integer
---@return string
function Document:line(line)
    local i = 0
    for text in (self.text .. '\n'):gmatch('(.-)\n') do
        if i == line then return text end
        i = i + 1
    end
    return ''
end

---The byte column of a position (in characters, as LSP has them) in its line;
---past the end of the line: its end
---@param pos lsp.Position
---@return integer col 0-based
---@return string line
function Document:column(pos)
    local line = self:line(pos.line)
    return vim.str_byteindex(line, 'utf-32', math.min(pos.character, vim.str_utfindex(line, 'utf-32')), false), line
end

---Whether byte `i` of `s` starts a character (or is past the end)
---@param s string
---@param i integer
---@return boolean
local function starts_char(s, i)
    local b = s:byte(i)
    return b == nil or b < 0x80 or b >= 0xC0
end

---What changed from `old` to `new`, as one replaced range
---@param old string
---@param new string
---@return integer from first changed codepoint
---@return integer to end of the replaced range in `old` (exclusive)
---@return string text what replaced it
local function diff(old, new)
    local prefix, max = 0, math.min(#old, #new)
    while prefix < max and old:byte(prefix + 1) == new:byte(prefix + 1) do
        prefix = prefix + 1
    end
    while prefix > 0 and not (starts_char(old, prefix + 1) and starts_char(new, prefix + 1)) do
        prefix = prefix - 1
    end
    local suffix = 0
    while suffix < max - prefix and old:byte(#old - suffix) == new:byte(#new - suffix) do
        suffix = suffix + 1
    end
    while suffix > 0 and not (starts_char(old, #old - suffix + 1) and starts_char(new, #new - suffix + 1)) do
        suffix = suffix - 1
    end
    local from = cps(old:sub(1, prefix))
    return from, from + cps(old:sub(prefix + 1, #old - suffix)), new:sub(prefix + 1, #new - suffix)
end

---Turn the changes since `base` into an edit for Storm, queued for flush
function Document:queue_pending()
    local old, old_spans = self.base, self.base_spans
    self.base, self.base_spans, self.pending = nil, nil, nil
    if old == nil then return end
    -- Changes that cancel out (e.g. undone right away): no edit, so Storm won't
    -- color the text again; the colors from before are right
    if old == self.text then
        self.spans = old_spans or self.spans
        return
    end
    local from, to, inserted = diff(old, self.text)
    self.edit_id = self.edit_id + 1
    table.insert(self.log, { id = self.edit_id, from = from, old = to - from, new = cps(inserted) })
    table.insert(self.queue, { self.edit_id, from, to, inserted })
end

---Apply a change from vim.lsp: the whole text. Touching changes become one edit.
---@param new_text string
function Document:change(new_text)
    if new_text == self.text then return end
    local from, to, inserted = diff(self.text, new_text)
    local new_to = from + cps(inserted)
    local pending = self.pending
    if pending and (from > pending[2] or to < pending[1]) then
        self:queue_pending() -- elsewhere: an edit of its own
        pending = nil
    end
    if not self.base then
        self.base, self.base_spans = self.text, self.spans
    end
    self.text = new_text
    -- The changed range in the current text
    local delta = cps(inserted) - (to - from)
    if pending then
        local stop = pending[2] >= to and pending[2] + delta or new_to
        self.pending = { math.min(pending[1], from), math.max(stop, new_to) }
    else
        self.pending = { from, new_to }
    end

    -- Characters keep their colors (after the change they move); new ones have
    -- none until Storm colors them. Storm sends no colors for a deletion that
    -- leaves a token's kind as it was, e.g. in a comment.
    local kept = {}
    for _, s in ipairs(self.spans) do
        if s[1] < from and s[2] > to and new_to == from then
            table.insert(kept, { s[1], s[2] + delta, s[3] }) -- a deletion inside it
        else
            if s[1] < from then table.insert(kept, { s[1], math.min(s[2], from), s[3] }) end
            if s[2] > to then table.insert(kept, { math.max(s[1], to) + delta, s[2] + delta, s[3] }) end
        end
    end
    self.spans = kept
end

---The edits for Storm since the last flush, in order: `{id, from, to, text}`
---@return [integer, integer, integer, string][]
function Document:flush()
    self:queue_pending()
    local queue = self.queue
    self.queue = {}
    return queue
end

---@return boolean
function Document:has_changes() return self.base ~= nil or #self.queue > 0 end

---Where an offset in the text of edit `id` is now; nil if an edit replaced it
---@param offset integer
---@param id integer
---@param is_end boolean the end of a range (exclusive)
---@return integer?
function Document:map(offset, id, is_end)
    for _, e in ipairs(self.log) do
        if e.id > id then
            local stop = e.from + e.old
            if is_end and offset <= e.from or not is_end and offset < e.from then
            elseif offset >= stop then
                offset = offset + e.new - e.old
            else
                return nil
            end
        end
    end
    return offset
end

---Apply Storm's `color` message: spans of `{length, kind or vim.NIL}` from
---`start`, in the text of edit `id`. Uncolored spans remove old colors.
---@param id integer
---@param start integer
---@param spans [integer, any][]
function Document:color(id, start, spans)
    local at = start
    local updates = {} ---@type {[1]: integer, [2]: integer, [3]: integer?}[]
    for _, span in ipairs(spans) do
        local s, e = self:map(at, id, false), self:map(at + span[1], id, true)
        if s and e and e > s then table.insert(updates, { s, e, kind_index[tostring(span[2])] }) end
        at = at + span[1]
    end
    local spans_now = self.spans
    for _, u in ipairs(updates) do
        local kept = {}
        for _, s in ipairs(spans_now) do
            if s[2] <= u[1] or s[1] >= u[2] then table.insert(kept, s) end
        end
        if u[3] then table.insert(kept, u) end
        spans_now = kept
    end
    table.sort(spans_now, function(a, b) return a[1] < b[1] end)
    self.spans = spans_now
    self.colored = math.max(self.colored, id)
    -- Storm sends colors in order: older edits are no longer needed to map
    self.log = vim.tbl_filter(function(e) return e.id > id end, self.log)
end

---@return boolean
function Document:up_to_date() return not self:has_changes() and self.colored >= self.edit_id end

---The spans as LSP semantic token data (relative positions, one token per line)
---@return integer[]
function Document:tokens()
    local starts, at = {}, 0
    for line in (self.text .. '\n'):gmatch('(.-)\n') do
        table.insert(starts, at)
        at = at + cps(line) + 1
    end
    local data, prev_line, prev_col, li = {}, 0, 0, 1
    for _, s in ipairs(self.spans) do
        local a, e = s[1], s[2]
        while li < #starts and starts[li + 1] <= a do
            li = li + 1
        end
        local l = li
        while a < e and l <= #starts do
            local line_end = (starts[l + 1] or math.huge) - 1 -- the newline isn't part of a token
            local stop = math.min(e, line_end)
            if stop > a then
                local line, col = l - 1, a - starts[l]
                vim.list_extend(
                    data,
                    { line - prev_line, line == prev_line and col - prev_col or col, stop - a, s[3], 0 }
                )
                prev_line, prev_col = line, col
            end
            l = l + 1
            a = starts[l] or e
        end
    end
    return data
end

return M
