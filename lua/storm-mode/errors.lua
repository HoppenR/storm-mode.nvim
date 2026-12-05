-- Storm's errors as LSP diagnostics, for the server. Locations are character
-- offsets: `@/path/to/file.bs(44-45): Syntax error: ...`
local M = {}

local Protocol = require('storm-mode.protocol')

---How many of the expected tokens of a syntax error to show
local EXPECTED_SHOWN = 5

---@class storm-mode.errors.item
---@field filename string absolute path
---@field lnum integer 1-based
---@field col integer 1-based byte column
---@field end_lnum? integer
---@field end_col? integer exclusive
---@field text string
---@field type 'E'|'I' 'I' for `here` (another location of the previous error)

---"Unexpected '}'. Expected:" followed by indented tokens → one line
---@param text string the message after the location
---@param tokens string[]
---@return string
local function condense_expected(text, tokens)
    if #tokens == 0 then return (text:gsub('%s*Expected:$', '')) end
    local shown = vim.list_slice(tokens, 1, EXPECTED_SHOWN)
    local more = #tokens > EXPECTED_SHOWN and string.format(' (+%d more)', #tokens - EXPECTED_SHOWN) or ''
    return text .. ' ' .. table.concat(shown, ', ') .. more
end

---Find error locations in files in Storm's output
---@param text string
---@return storm-mode.errors.item[]
function M.parse(text)
    local lines = vim.split(text:gsub('\r\n', '\n'), '\n', { plain = true })
    local items = {}
    local cache = {}
    local i = 1
    while i <= #lines do
        local file, from, to, msg = lines[i]:match('@([^(\t]+)%((%d+)%-?(%d*)%): (.*)$')
        i = i + 1
        if file and (msg:match('^[%a ]+ error:') or msg == 'here') then
            -- An "Expected:" list follows on indented lines
            local tokens = {}
            if msg:match('Expected:$') then
                while i <= #lines and lines[i]:match('^%s+%S') do
                    table.insert(tokens, vim.trim(lines[i]))
                    i = i + 1
                end
            end
            local path = vim.fn.fnamemodify(file, ':p')
            if cache[path] == nil then
                cache[path] = vim.fn.isdirectory(path) == 0 and Protocol.file_lines(path) or false
            end
            local flines = cache[path]
            if flines then
                local lnum, col = Protocol.char_pos(flines, tonumber(from) --[[@as integer]])
                local item = {
                    filename = path,
                    lnum = lnum,
                    col = col,
                    text = condense_expected(msg, tokens),
                    type = msg == 'here' and 'I' or 'E',
                }
                if to ~= '' then
                    item.end_lnum, item.end_col = Protocol.char_pos(flines, tonumber(to) --[[@as integer]])
                end
                table.insert(items, item)
            end
        end
    end
    return items
end

---An error as an LSP diagnostic
---@param item storm-mode.errors.item
---@param line_of fun(row: integer): string the text of a line (0-based)
---@return lsp.Diagnostic
function M.to_lsp(item, line_of)
    local function position(lnum, col)
        return { line = lnum - 1, character = vim.str_utfindex(line_of(lnum - 1), 'utf-32', col - 1, false) }
    end
    return {
        range = {
            start = position(item.lnum, item.col),
            ['end'] = position(item.end_lnum or item.lnum, item.end_col or item.col),
        },
        message = item.text,
        severity = item.type == 'I' and vim.lsp.protocol.DiagnosticSeverity.Hint
            or vim.lsp.protocol.DiagnosticSeverity.Error,
        source = 'storm',
    }
end

return M
