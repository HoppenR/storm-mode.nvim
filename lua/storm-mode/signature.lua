---Signature help (i_<C-s>): the overloads of the function being called at the
---cursor, with the current parameter highlighted
local M = {}

local Complete = require('storm-mode.complete')
local Names = require('storm-mode.names')

---Lines before the cursor that are searched for the start of the call
local MAX_LINES = 30
local ns_id = vim.api.nvim_create_namespace('storm-mode.signature')

---Words before `(` that don't call a function
local KEYWORDS = {
    ['if'] = true,
    ['while'] = true,
    ['for'] = true,
    ['return'] = true,
    ['catch'] = true,
    ['switch'] = true,
    ['until'] = true,
    ['and'] = true,
    ['or'] = true,
}

---The call that `text` (everything up to the cursor) ends inside: the name before
---the unmatched `(`, and the number of the argument the cursor is in. Strings and
---comments are skipped.
---@param text string
---@return string? name
---@return integer? argument 1-based
---@return integer? pos byte index of the `(` in `text`
function M.find_call(text)
    local stack = {} ---@type {char: string, pos: integer, commas: integer}[]
    local i, n = 1, #text
    while i <= n do
        local c = text:sub(i, i)
        if c == '"' then
            i = i + 1
            while i <= n do
                local d = text:sub(i, i)
                if d == '\\' then
                    i = i + 1
                elseif d == '"' then
                    break
                end
                i = i + 1
            end
        elseif c == '/' and text:sub(i + 1, i + 1) == '/' then
            i = text:find('\n', i, true) or n
        elseif c == '/' and text:sub(i + 1, i + 1) == '*' then
            local close = text:find('*/', i + 2, true)
            i = close and close + 1 or n
        elseif c == '(' or c == '[' or c == '{' then
            table.insert(stack, { char = c, pos = i, commas = 0 })
        elseif c == ')' or c == ']' or c == '}' then
            table.remove(stack)
        elseif c == ',' and #stack > 0 then
            stack[#stack].commas = stack[#stack].commas + 1
        end
        i = i + 1
    end
    local open = stack[#stack]
    if open == nil or open.char ~= '(' then return nil end
    local name = text:sub(1, open.pos - 1):match('([%a_][%w_.:]*)%s*$') -- core:clamp in Basic Storm
    if name == nil or KEYWORDS[name] then return nil end
    return name, open.commas + 1, open.pos
end

---Lines of the float (one per overload) and the byte range of the active
---parameter in each
---@param docs any[] documentation entries
---@param argument integer
---@return string[] lines
---@return {[1]: integer, [2]: integer, [3]: integer}[] ranges row (0-based), start, end
function M.render(docs, argument)
    local lines, ranges = {}, {}
    for _, doc in ipairs(docs) do
        if type(doc[1]) == 'string' and Names.is_function(doc) then
            local label, params = doc[1] .. '(', {}
            for _, param in ipairs(type(doc[2]) == 'table' and doc[2] or {}) do
                if type(param) == 'table' and param[1] ~= 'this' then
                    local text = type(param[2]) == 'string' and param[2] or 'void'
                    if type(param[1]) == 'string' and param[1] ~= '' then text = text .. ' ' .. param[1] end
                    table.insert(params, text)
                end
            end
            for j, text in ipairs(params) do
                if j > 1 then label = label .. ', ' end
                if j == argument then table.insert(ranges, { #lines, #label, #label + #text }) end
                label = label .. text
            end
            table.insert(lines, label .. ')')
        end
    end
    return lines, ranges
end

---The call the cursor is in: its name, the argument the cursor is in, and the
---position of its `(` (0-based row and byte column), which identifies it
---@param bufnr integer
---@return string? name
---@return integer? argument
---@return integer[]? open
local function call_at_cursor(bufnr)
    local row, col = unpack(vim.api.nvim_win_get_cursor(0))
    local first = math.max(row - MAX_LINES, 1)
    local lines = vim.api.nvim_buf_get_lines(bufnr, first - 1, row, false)
    lines[#lines] = lines[#lines]:sub(1, col)
    local text = table.concat(lines, '\n')
    local name, argument, pos = M.find_call(text)
    if name == nil then return nil end
    name = Names.to_storm(name)
    local before = text:sub(1, pos - 1)
    local _, newlines = before:gsub('\n', '')
    local line_start = before:match('.*\n()') or 1
    return name, argument, { first - 1 + newlines, pos - line_start }
end

---The open float: what it shows, and for which call
---@type {win: integer, buf: integer, source: integer, open: integer[], docs: any[]}?
local float
local augroup = vim.api.nvim_create_augroup('StormModeSignature', { clear = true })

local function close()
    vim.api.nvim_clear_autocmds({ group = augroup })
    if float and vim.api.nvim_win_is_valid(float.win) then vim.api.nvim_win_close(float.win, true) end
    float = nil
end

---Highlight the active parameter in each overload
---@param argument integer
local function highlight(argument)
    if float == nil then return end
    local _, ranges = M.render(float.docs, argument)
    vim.api.nvim_buf_clear_namespace(float.buf, ns_id, 0, -1)
    for _, range in ipairs(ranges) do
        vim.api.nvim_buf_set_extmark(float.buf, ns_id, range[1], range[2], {
            end_col = range[3],
            hl_group = 'LspSignatureActiveParameter',
        })
    end
end

---While typing: follow the argument the cursor is in, close when it leaves the call
local function update()
    if float == nil then return end
    local name, argument, open = call_at_cursor(float.source)
    if name == nil or not vim.deep_equal(open, float.open) then
        close()
        return
    end
    highlight(argument --[[@as integer]])
end

---Show the signatures of the call at the cursor in a float above it. It follows
---the argument being typed, and closes when the cursor leaves the call or
---insert mode.
function M.show()
    local bufnr = vim.api.nvim_get_current_buf()
    local name, argument, open = call_at_cursor(bufnr)
    if name == nil then
        vim.notify('Storm: the cursor is not in a function call', vim.log.levels.WARN)
        return
    end
    local docs = Names.docs(name, Complete.context(bufnr), Names.use_prefixes(bufnr)) or {}
    local text = M.render(docs, argument or 1)
    if #text == 0 then
        vim.notify(string.format('Storm: no signature found for %s', name), vim.log.levels.WARN)
        return
    end
    close()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, text)
    local width = 1
    for _, line in ipairs(text) do
        width = math.max(width, vim.fn.strdisplaywidth(line))
    end
    local win = vim.api.nvim_open_win(buf, false, {
        relative = 'cursor',
        anchor = 'SW', -- above the cursor line, like LSP signature help
        row = 0,
        col = 0,
        width = math.min(width, vim.o.columns - 2),
        height = #text,
        style = 'minimal',
        border = 'rounded',
        focusable = false,
    })
    vim.bo[buf].bufhidden = 'wipe'
    float = {
        win = win,
        buf = buf,
        source = bufnr,
        open = open --[[@as integer[] ]],
        docs = docs,
    }
    highlight(argument --[[@as integer]])
    vim.api.nvim_create_autocmd({ 'CursorMovedI', 'TextChangedI' }, {
        group = augroup,
        buffer = bufnr,
        callback = update,
    })
    vim.api.nvim_create_autocmd({ 'InsertLeave', 'BufLeave', 'WinLeave' }, {
        group = augroup,
        buffer = bufnr,
        callback = close,
    })
end

---The open float's window, for tests
---@return integer?
function M._win() return float and float.win end

return M
