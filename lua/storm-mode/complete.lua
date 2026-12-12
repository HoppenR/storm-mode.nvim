-- Name completion: the items the server offers (textDocument/completion), the
-- REPL buffer's 'omnifunc', and completion of names for `:Storm doc`
local M = {}

---Milliseconds to wait for Storm's names
local TIMEOUT_MS = 2000

---Characters of a name
---@param bufnr integer
---@return string
function M.name_char(bufnr) return require('storm-mode.names').basic_storm(bufnr) and '[%w_.:]' or '[%w_.]' end

---Context for name queries: the directory (package) of the buffer's file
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

---The name at byte column `col` (0-based) of `line`, including dots, in
---Storm's notation (`core.Str`)
---@param line string
---@param col integer
---@param bufnr integer the buffer, for its notation
---@return string?
function M.name_at(line, col, bufnr)
    local s, e = name_range(line, col, M.name_char(bufnr))
    if s == nil then return nil end
    local name = line:sub(s, e):gsub('^[.:]+', ''):gsub('[.:]+$', '')
    return name ~= '' and require('storm-mode.names').to_storm(name) or nil
end

---Where the name being typed before column `col` starts (0-based bytes)
---@param line string
---@param col integer
---@param bufnr integer
---@return integer
function M.word_start(line, col, bufnr)
    local start, char = col, M.name_char(bufnr)
    while start > 0 and line:sub(start, start):match(char) do
        start = start - 1
    end
    return start
end

---The name under the cursor (for `:Storm doc`)
---@return string?
function M.name_at_cursor()
    return M.name_at(vim.api.nvim_get_current_line(), vim.api.nvim_win_get_cursor(0)[2], vim.api.nvim_get_current_buf())
end

---The last part of a name, as shown in the menu: `toS` for `myVar.toS`
---@param name string
---@return string
local function short(name) return (name:gsub('^[^(]*[.:]', '')) end

---A name to offer, with its overloads
---@class storm-mode.complete.choice
---@field word string what to insert
---@field label string what the menu shows
---@field signatures string[]
---@field fn boolean? a function
---@field params boolean? every overload takes parameters

---The names to offer for Storm's suggestions: one per name, overloads together
---@param names string[] from Names.complete
---@return storm-mode.complete.choice[]
function M.choices(names)
    local choices, by_word = {}, {}
    for _, full in ipairs(names) do
        local word = full:match('^[^(]*')
        local choice = by_word[word]
        if choice == nil then
            choice = { word = word, label = short(full), signatures = {} }
            by_word[word] = choice
            table.insert(choices, choice)
        end
        table.insert(choice.signatures, full)
        local params = full:match('%((.*)%)$')
        if params then choice.fn = true end
        -- Storm lists a free function without parameters as `f`, without ()
        choice.params = (choice.params == nil or choice.params) and params ~= nil and params ~= ''
    end
    for _, choice in ipairs(choices) do
        if #choice.signatures > 1 then choice.label = short(choice.word) .. '(…)' end
    end
    return choices
end

---A choice as an LSP completion item replacing `range`. A function whose
---overloads all take parameters is a snippet `f($0)`; otherwise just `f`
---(Basic Storm calls it without parentheses). The documentation comes with
---completionItem/resolve (vim.lsp resolves only items without it).
---@param choice storm-mode.complete.choice
---@param range lsp.Range
---@param uri string the document's
---@return lsp.CompletionItem
function M.item(choice, range, uri)
    local snippet = choice.params
    local text = choice.word .. (snippet and '($0)' or '')
    return {
        label = choice.label,
        labelDetails = { description = '[Storm]' },
        -- Matched against all that `range` replaces (`u.to`), not just the label
        filterText = choice.word,
        kind = choice.fn and vim.lsp.protocol.CompletionItemKind.Function or nil,
        insertTextFormat = snippet and vim.lsp.protocol.InsertTextFormat.Snippet or nil,
        textEdit = { range = range, newText = text },
        data = { uri = uri, signatures = choice.signatures },
    }
end

---'omnifunc' of the REPL buffer, which isn't attached to Storm's client
---@param findstart integer
---@param base string
---@return integer|table[]
function M.omnifunc(findstart, base)
    local bufnr = vim.api.nvim_get_current_buf()
    if findstart == 1 then
        return M.word_start(vim.api.nvim_get_current_line(), vim.api.nvim_win_get_cursor(0)[2], bufnr)
    end
    local params = { query = base, scope = require('storm-mode.names').scope(bufnr) }
    local names = require('storm-mode.lsp').request_sync(bufnr, 'storm/complete', params, TIMEOUT_MS) or {}
    return vim.tbl_map(
        function(c)
            return { word = c.word, abbr = c.label, kind = c.fn and 'f' or nil, info = table.concat(c.signatures, '\n') }
        end,
        M.choices(names)
    )
end

---Completion for `:Storm doc {name}`: names can contain spaces, so only the
---part after the last typed word is returned
---@param arg_lead string the word being completed
---@param full_lead string everything typed after `:Storm doc `
---@return string[]
function M.complete_cmdline(arg_lead, full_lead)
    local result = {}
    local skip = #full_lead - #arg_lead
    local params = { query = full_lead, scope = require('storm-mode.names').scope(vim.api.nvim_get_current_buf()) }
    for _, name in ipairs(require('storm-mode.lsp').request_sync(nil, 'storm/complete', params, TIMEOUT_MS) or {}) do
        if vim.startswith(name, full_lead) then table.insert(result, name:sub(skip + 1)) end
    end
    return result
end

return M
