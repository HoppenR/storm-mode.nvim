---Name completion with Storm's `complete-name` (no local variables): a source
---in 'complete', for i_CTRL-N, i_CTRL-P and 'autocomplete'
local M = {}

local Config = require('storm-mode.config')
local Lsp = require('storm-mode.lsp')
local sym = require('storm-mode.protocol').sym

---Milliseconds to wait for Storm; it may have to compile a package first
local TIMEOUT_MS = 2000
---For the 'complete' source: don't hold up typing
local SOURCE_TIMEOUT_MS = 200

---The 'complete' entry storm-mode adds to its buffers (see M.source)
M.SOURCE = "Fv:lua.require'storm-mode.complete'.source"
---Characters that can be part of a name: `core.Str`, and `core:Str` in Basic Storm
---@param bufnr integer
---@return string
local function name_char(bufnr) return require('storm-mode.names').basic_storm(bufnr) and '[%w_.:]' or '[%w_.]' end

---Context sent with name queries: the directory of the buffer's file, which
---lets Storm resolve names in that package
---@param bufnr? integer
---@return string
function M.context(bufnr)
    bufnr = bufnr or vim.api.nvim_get_current_buf()
    -- The REPL buffer: the package of the buffer it was opened from
    local repl = package.loaded['storm-mode.repl']
    if repl and repl.buf() == bufnr and repl.source() then bufnr = repl.source() end
    local name = vim.api.nvim_buf_get_name(bufnr)
    if name ~= '' and not name:match('^%a[%w+.-]*://') then return vim.fn.fnamemodify(name, ':p:h') end
    return vim.fn.getcwd()
end

---Names that Storm suggests for `query` (e.g. "core.St" → "core.Str", ...)
---@param query string
---@param context? string defaults to M.context()
---@param timeout_ms? integer
---@return string[]
function M.names(query, context, timeout_ms)
    context = context or M.context()
    local reply = Lsp.request_sync({ sym 'complete-name', query, context }, timeout_ms or TIMEOUT_MS)
    local names = {}
    for _, name in ipairs(reply or {}) do
        if type(name) == 'string' then table.insert(names, name) end
    end
    table.sort(names)
    return names
end

---Byte range of the name around column `col` (0-based) in `line`
---@param line string
---@param col integer
---@return integer? start 1-based
---@return integer? stop 1-based, inclusive
local function name_range(line, col, char)
    local s = col + 1
    if not line:sub(s, s):match(char) then return nil end
    local e = s
    while s > 1 and line:sub(s - 1, s - 1):match(char) do
        s = s - 1
    end
    while e < #line and line:sub(e + 1, e + 1):match(char) do
        e = e + 1
    end
    return s, e
end

---The name under the cursor, including dots (`core.Str`), in Storm's notation
---(`core:Str` in Basic Storm gives `core.Str`)
---@return string?
function M.name_at_cursor()
    local line = vim.api.nvim_get_current_line()
    local s, e = name_range(line, vim.api.nvim_win_get_cursor(0)[2], name_char(vim.api.nvim_get_current_buf()))
    if s == nil then return nil end
    local name = line:sub(s, e):gsub('^[.:]+', ''):gsub('[.:]+$', '')
    return name ~= '' and require('storm-mode.names').to_storm(name) or nil
end

---The last part of a name, as shown in the menu: `toS` for `myVar.toS`
---@param name string
---@return string
local function short(name) return (name:gsub('^[^(]*[.:]', '')) end

---Completion items for `base`, one per name, with the overloads in `info`
---@param base string
---@param bufnr integer
---@param timeout_ms? integer
---@return table[]
function M.items(base, bufnr, timeout_ms)
    local items, by_word = {}, {}
    for _, full in ipairs(require('storm-mode.names').complete(base, bufnr, timeout_ms)) do
        local word = full:match('^[^(]*')
        local item = by_word[word]
        if item == nil then
            item = { word = word, abbr = short(full), menu = '[Storm]', signatures = {}, user_data = { storm = {} } }
            by_word[word] = item
            table.insert(items, item)
        end
        table.insert(item.signatures, full)
        -- Storm lists parameters only when there are some; <C-y> puts the cursor
        -- inside the () only if every overload needs arguments
        local params = full:match('%((.*)%)$')
        if params then
            local storm = item.user_data.storm
            item.kind = 'f'
            storm.params = (storm.params == nil or storm.params) and params ~= ''
            storm.fn = true
        end
    end
    for _, item in ipairs(items) do
        if #item.signatures > 1 then item.abbr = short(item.word) .. '(…)' end
        item.info = table.concat(item.signatures, '\n')
        item.signatures = nil
    end
    return items
end

---Start column of the name before the cursor, and the cursor column
---@return integer start
---@return integer col
local function name_start()
    local line = vim.api.nvim_get_current_line()
    local col = vim.api.nvim_win_get_cursor(0)[2] -- cursor is after the text
    local start = col
    local char = name_char(vim.api.nvim_get_current_buf())
    while start > 0 and line:sub(start, start):match(char) do
        start = start - 1
    end
    return start, col
end

---'complete' source (M.SOURCE) for CTRL-N/CTRL-P and 'autocomplete', which call it
---the same way: waits for `autocomplete_min_chars` typed characters
---@param findstart integer
---@param base string
---@return integer|table[]
function M.source(findstart, base)
    if findstart == 1 then
        local start, col = name_start()
        if col - start < Config.autocomplete_min_chars then
            return -3 -- too short: cancel silently
        end
        return start
    end
    return M.items(base, vim.api.nvim_get_current_buf(), SOURCE_TIMEOUT_MS)
end

---CompleteDone in storm-mode buffers: accepting a function with <C-y> adds
---`()` after it, with the cursor inside if it takes parameters
---@param item? table the completed item (default |v:completed_item|)
---@param reason? string why completion ended (default `v:event.reason`)
function M.on_complete_done(item, reason)
    item = item or vim.v.completed_item
    reason = reason or vim.v.event.reason
    local data = item.user_data
    if reason ~= 'accept' or type(data) ~= 'table' or type(data.storm) ~= 'table' then return end
    local bufnr = vim.api.nvim_get_current_buf()
    local params = data.storm.params
    if not data.storm.fn then
        -- Storm completes a function without parameters like any name: ask
        local Names = require('storm-mode.names')
        local docs = Names.lookup(item.word, bufnr)
        if not vim.iter(docs):any(Names.is_function) then return end
        params = false
    end
    local row, col = unpack(vim.api.nvim_win_get_cursor(0))
    if vim.api.nvim_get_current_line():sub(col + 1, col + 1) == '(' then return end -- already called
    vim.api.nvim_buf_set_text(bufnr, row - 1, col, row - 1, col, { '()' })
    vim.api.nvim_win_set_cursor(0, { row, col + (params and 1 or 2) })
end

---Completion for `:Storm doc {name}`. Names can contain spaces
---(`clamp(core.Byte, core.Byte)`) while the command line only replaces the last
---word, so only the part after `full_lead`'s last word is returned.
---@param arg_lead string the word being completed
---@param full_lead string everything typed after `:Storm doc `
---@return string[]
function M.complete_cmdline(arg_lead, full_lead)
    local result = {}
    local skip = #full_lead - #arg_lead
    for _, name in ipairs(M.names(full_lead)) do
        if vim.startswith(name, full_lead) then table.insert(result, name:sub(skip + 1)) end
    end
    return result
end

return M
