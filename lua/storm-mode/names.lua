---Looking up names in Storm, as a Basic Storm file sees them. Storm resolves a
---name in a package (the context) and `core`, but doesn't know the file's `use`
---statements: unqualified names are also tried in each `use`d package.
local M = {}

local Lsp = require('storm-mode.lsp')
local sym = require('storm-mode.protocol').sym

---Milliseconds to wait for documentation; Storm may have to compile a package
local DOC_TIMEOUT_MS = 3000

---Whether a buffer writes names in Basic Storm's notation (`core:io:Url`
---rather than Storm's `core.io.Url`): .bs files and the REPL buffer
---@param bufnr integer
---@return boolean
function M.basic_storm(bufnr)
    local repl = package.loaded['storm-mode.repl']
    if repl and repl.buf() == bufnr then return true end
    return vim.api.nvim_buf_get_name(bufnr):match('%.bs$') ~= nil
end

---A name as Storm writes it: `core:io:Url` → `core.io.Url`
---@param name string
---@return string
function M.to_storm(name) return (name:gsub(':', '.')) end

---Package prefixes from the `use` statements in a buffer: `use core:io;` gives
---"core.io.". In the REPL buffer, `bs> use core:io` (the top loop's form) too.
---@param bufnr integer
---@return string[]
function M.use_prefixes(bufnr)
    local prefixes, seen = {}, {}
    for _, line in ipairs(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)) do
        local pkg = line:gsub('^%w+> ', ''):match('^%s*use%s+([%w_.:]+)%s*;?%s*$')
        if pkg then
            local prefix = M.to_storm(pkg) .. '.'
            if not seen[prefix] then
                seen[prefix] = true
                table.insert(prefixes, prefix)
            end
        end
    end
    return prefixes
end

---Whether a name says which package it is in (`core.io.Url`). Dots in parameter
---types (`print(core.Str)`) don't count.
---@param name string
---@return boolean
function M.is_qualified(name) return name:match('^[^(]*'):find('.', 1, true) ~= nil end

---A member signature without the object it's called on: `toS(core.Object)` → `toS()`
---@param signature string
---@return string
local function without_this(signature) return (signature:gsub('%(([^,()]*),?%s*', '(', 1)) end

---Completions for `query` (Storm's notation), and for an unqualified query also
---those in each `use`d package (as written, without the package). When nothing
---matches `x.y`, `x` is taken for an object: members every object has
---(core.Object: `toS`, ...).
---@param query string
---@param bufnr integer
---@param timeout_ms? integer
---@return string[]
local function lookup(query, bufnr, timeout_ms)
    local Complete = require('storm-mode.complete')
    local context = Complete.context(bufnr)
    local names = Complete.names(query, context, timeout_ms)
    local seen = {}
    for _, name in ipairs(names) do
        seen[name] = true
    end
    if query ~= '' and not M.is_qualified(query) then
        for _, prefix in ipairs(M.use_prefixes(bufnr)) do
            for _, name in ipairs(Complete.names(prefix .. query, context, timeout_ms)) do
                local short = vim.startswith(name, prefix) and name:sub(#prefix + 1) or name
                if not seen[short] then
                    seen[short] = true
                    table.insert(names, short)
                end
            end
        end
    end
    local object, member = query:match('^(.+)%.([%w_]*)$')
    if #names == 0 and object then
        for _, name in ipairs(Complete.names('core.Object.' .. member, context, timeout_ms)) do
            local rest = name:match('^core%.Object%.(.*)$')
            if rest and rest:match('^[%a_]') and not rest:match('^__') then
                table.insert(names, object .. '.' .. without_this(rest))
            end
        end
    end
    table.sort(names)
    return names
end

---Completions for `query` as typed. In Basic Storm's notation (`core:io:U`) Storm
---is asked in its own (`core.io.U`), and answers come back as typed (`core:io:Url`).
---@param query string
---@param bufnr integer
---@param timeout_ms? integer
---@return string[]
function M.complete(query, bufnr, timeout_ms)
    if not query:find(':', 1, true) then return lookup(query, bufnr, timeout_ms) end
    local separators = {}
    for sep in query:gmatch('[:.]') do
        table.insert(separators, sep)
    end
    return vim.tbl_map(function(name)
        local head, params = name:match('^([^(]*)(.*)$')
        local i = 0
        head = head:gsub('%.', function()
            i = i + 1
            return separators[i] or '.'
        end)
        return head .. params
    end, lookup(M.to_storm(query), bufnr, timeout_ms))
end

---Storm's documentation for exactly `name`: one entry per match (overloads),
---`(name params notes visibility body pos refs)`
---@param name string
---@param context string
---@return any[]? docs nil on error
---@return string? err
function M.documentation(name, context)
    local reply, err = Lsp.request_sync({ sym 'documentation', name, context }, DOC_TIMEOUT_MS)
    if reply == nil then return nil, err end
    local docs = reply[1]
    if type(docs) ~= 'table' then
        return {} -- (documentation nil): no such name
    end
    return docs
end

---Whether a documentation entry is a function: functions have a return type
---note (`->`), also without parameters; types and packages don't
---@param doc any[]
---@return boolean
function M.is_function(doc)
    if type(doc[3]) ~= 'table' then return false end
    for _, note in ipairs(doc[3]) do
        if type(note) == 'table' and note[1] == '->' then return true end
    end
    return false
end

---Documentation for a name as written in a file: the name itself and, if it's
---unqualified, the name in each of `prefixes` (from M.use_prefixes). A function
---outside the context's package is only found with its parameters
---(`print(core.Str)`): those are found through completion.
---@param name string
---@param context string
---@param prefixes? string[]
---@return any[]? docs nil on error
---@return string? err
function M.docs(name, context, prefixes)
    local candidates = { name }
    if not M.is_qualified(name) then
        for _, prefix in ipairs(prefixes or {}) do
            table.insert(candidates, prefix .. name)
        end
    end
    local result, seen = {}, {}
    local function add(docs)
        for _, doc in ipairs(docs) do
            local key = vim.inspect({ doc[1], doc[2], doc[6] })
            if not seen[key] then
                seen[key] = true
                table.insert(result, doc)
            end
        end
    end
    for i, candidate in ipairs(candidates) do
        local docs, err = M.documentation(candidate, context)
        if docs == nil then
            if i == 1 then return nil, err end
            docs = {}
        end
        if #docs == 0 and not candidate:find('(', 1, true) then
            for _, full in ipairs(require('storm-mode.complete').names(candidate, context)) do
                if full:match('^[^(]*') == candidate and full ~= candidate then
                    add(M.documentation(full, context) or {})
                end
            end
        end
        add(docs)
    end
    return result
end

---M.docs for a name in a buffer; {} on error
---@param name string
---@param bufnr integer
---@return any[]
function M.lookup(name, bufnr)
    return M.docs(name, require('storm-mode.complete').context(bufnr), M.use_prefixes(bufnr)) or {}
end

return M
