-- Storm's message format: s-expressions in a binary encoding
local M = {}

---Decoded s-expressions:
--- - nil (tag 0x00)       → vim.NIL
--- - list (tag 0x01)      → Lua array; an improper tail is stored in the `tail`
---                          field, e.g. `(a . "b")` → `{ sym 'a', tail = 'b' }`
--- - number (tag 0x02)    → integer
--- - string (tag 0x03)    → string
--- - symbol (0x04, 0x05)  → storm-mode.sym
---@alias storm-mode.sexp storm-mode.sexp.list | integer | string | storm-mode.sym | vim.NIL
---@class storm-mode.sexp.list: { [integer]: storm-mode.sexp }
---@field tail? storm-mode.sexp improper tail of a dotted list

local sym_mt = {}

---@class storm-mode.sym
---@field protected __sym string
---@param name string
---@return storm-mode.sym
function M.sym(name) return setmetatable({ __sym = name }, sym_mt) end

---@param value any
---@return boolean
function M.is_sym(value) return type(value) == 'table' and getmetatable(value) == sym_mt end

function sym_mt.__tostring(self) return self.__sym end

function sym_mt.__eq(lhs, rhs) return lhs.__sym == rhs.__sym end

---Encodes and decodes the messages of one connection (symbol ids are per connection)
---@class storm-mode.protocol.codec
---@field sym_to_id table<string, integer>
---@field id_to_sym table<integer, storm-mode.sym>
---@field next_id integer
local Codec = {}
Codec.__index = Codec

---A codec for a new connection
---@return storm-mode.protocol.codec
function M.new() return setmetatable({ sym_to_id = {}, id_to_sym = {}, next_id = 1 }, Codec) end

---Encode as 4 bytes (32-bit unsigned, big-endian order)
---@param num integer
---@return string
local function enc_number(num)
    return string.char(
        math.floor(num / 2 ^ 24) % 256,
        math.floor(num / 2 ^ 16) % 256,
        math.floor(num / 2 ^ 8) % 256,
        num % 256
    )
end

---Prefix a string with its length
---@param str string
---@return string
local function enc_string(str) return enc_number(#str) .. str end

---Encode symbol, new (0x4) or old (0x5)
---@param codec storm-mode.protocol.codec
---@param s storm-mode.sym
---@return string
local function enc_sym(codec, s)
    local name = tostring(s)
    local id = codec.sym_to_id[name]
    if id then return string.char(0x5) .. enc_number(id) end
    id = codec.next_id
    codec.next_id = id + 1
    codec.sym_to_id[name] = id
    codec.id_to_sym[id] = s
    return string.char(0x4) .. enc_number(id) .. enc_string(name)
end

local enc_list

---@param codec storm-mode.protocol.codec
---@param val storm-mode.sexp
---@param out string[]
local function enc_value(codec, val, out)
    local t = type(val)
    if val == vim.NIL then
        out[#out + 1] = string.char(0x0)
    elseif t == 'number' then
        out[#out + 1] = string.char(0x2) .. enc_number(val)
    elseif t == 'string' then
        out[#out + 1] = string.char(0x3) .. enc_string(val)
    elseif M.is_sym(val) then
        out[#out + 1] = enc_sym(codec, val --[[@as storm-mode.sym]])
    elseif t == 'table' then
        enc_list(codec, val, out)
    else
        error('Unexpected val type: ' .. t)
    end
end

---@param codec storm-mode.protocol.codec
---@param list storm-mode.sexp.list
---@param out string[]
function enc_list(codec, list, out)
    for _, val in ipairs(list) do
        out[#out + 1] = string.char(0x1)
        enc_value(codec, val, out)
    end
    enc_value(codec, list.tail or vim.NIL, out)
end

---@param message storm-mode.sexp.list
---@return string
function Codec:encode(message)
    local out = {}
    enc_list(self, message, out)
    local body = table.concat(out)
    return string.char(0x0) .. enc_number(#body) .. body
end

---@param s string
---@param p integer
---@return integer, integer
local function dec_number(s, p)
    local a, b, c, d = s:byte(p, p + 3)
    if d == nil then error('truncated number', 0) end
    return ((a * 0x100 + b) * 0x100 + c) * 0x100 + d, p + 4
end

---@param s string
---@param p integer
---@return string, integer
local function dec_string(s, p)
    local len
    len, p = dec_number(s, p)
    if p + len - 1 > #s then error('truncated string', 0) end
    return s:sub(p, p + len - 1), p + len
end

local dec_entry

---Decode a list, starting after its first 0x01 tag
---@param codec storm-mode.protocol.codec
---@param s string
---@param p integer
---@return storm-mode.sexp.list, integer
local function dec_list(codec, s, p)
    local list = {}
    local value
    value, p = dec_entry(codec, s, p)
    list[1] = value
    while s:byte(p) == 0x01 do
        value, p = dec_entry(codec, s, p + 1)
        list[#list + 1] = value
    end
    local tail
    tail, p = dec_entry(codec, s, p)
    if tail ~= vim.NIL then list.tail = tail end
    return list, p
end

---@param codec storm-mode.protocol.codec
---@param s string
---@param p integer
---@return storm-mode.sexp, integer
function dec_entry(codec, s, p)
    local tag = s:byte(p)
    p = p + 1
    if tag == 0x00 then
        return vim.NIL, p
    elseif tag == 0x01 then
        return dec_list(codec, s, p)
    elseif tag == 0x02 then
        return dec_number(s, p)
    elseif tag == 0x03 then
        return dec_string(s, p)
    elseif tag == 0x04 then
        local id, name
        id, p = dec_number(s, p)
        name, p = dec_string(s, p)
        local new_sym = M.sym(name)
        codec.sym_to_id[name] = id
        codec.id_to_sym[id] = new_sym
        return new_sym, p
    elseif tag == 0x05 then
        local id
        id, p = dec_number(s, p)
        local known = codec.id_to_sym[id]
        if known == nil then error('unknown symbol id ' .. id, 0) end
        return known, p
    elseif tag == nil then
        error('truncated message', 0)
    end
    error(string.format('invalid tag 0x%02x', tag), 0)
end

---Decode the first message in `buffer`: `string, rest` for text output,
---`message, rest`, `nil, buffer` if incomplete, or `nil, rest, err` (skipped)
---@param buffer string
---@return storm-mode.sexp.list|string|nil message
---@return string rest
---@return string? err
function Codec:decode(buffer)
    if #buffer == 0 then return nil, '' end

    if buffer:byte(1) ~= 0x00 then
        local stop = buffer:find('\0', 1, true)
        if stop then return buffer:sub(1, stop - 1), buffer:sub(stop) end
        return buffer, ''
    end

    if #buffer < 5 then return nil, buffer end
    local len = dec_number(buffer, 2)
    local body_end = 5 + len
    if #buffer < body_end then return nil, buffer end

    local body = buffer:sub(6, body_end)
    local rest = buffer:sub(body_end + 1)
    local ok, value, next_p = pcall(dec_entry, self, body, 1)
    if not ok then return nil, rest, 'failed to decode message: ' .. tostring(value) end
    if next_p ~= #body + 1 then return nil, rest, string.format('message has %d trailing bytes', #body + 1 - next_p) end
    if type(value) ~= 'table' or M.is_sym(value) then return nil, rest, 'message is not a list' end
    return value, rest
end

-- Positions: Storm counts characters

---Text of a file: from a loaded buffer if there is one, otherwise from disk
---@param path string
---@return string[]?
function M.file_lines(path)
    local bufnr = vim.fn.bufnr(path)
    if bufnr ~= -1 and vim.api.nvim_buf_is_loaded(bufnr) then return vim.api.nvim_buf_get_lines(bufnr, 0, -1, false) end
    if vim.fn.filereadable(path) == 1 then return vim.fn.readfile(path) end
    return nil
end

---Line and byte column of a character offset; past the end: the last line
---@param lines string[]
---@param offset integer
---@return integer lnum 1-based
---@return integer col 1-based
function M.char_pos(lines, offset)
    for i, line in ipairs(lines) do
        local chars = vim.str_utfindex(line, 'utf-32')
        if offset <= chars then return i, vim.str_byteindex(line, 'utf-32', offset, false) + 1 end
        offset = offset - chars - 1 -- the newline
    end
    return math.max(#lines, 1), 1
end

return M
