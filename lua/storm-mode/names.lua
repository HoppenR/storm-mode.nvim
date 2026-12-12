-- Looking up names as a file sees them: Storm doesn't know `use` statements, so
-- unqualified names are also tried in each used package
local M = {}

local sym = require('storm-mode.protocol').sym

---Sends a message to Storm and returns its reply (without the header), or nil
---and an error (see `ask` in server.lua)
---@alias storm-mode.names.ask fun(message: storm-mode.sexp.list): any[]?, string?

---Where a name is looked up: the package directory, and the packages used
---@class storm-mode.names.scope
---@field context string see Complete.context
---@field prefixes string[] see M.use_prefixes

---Whether a buffer uses Basic Storm's `core:io:Url` notation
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

---Package prefixes from a buffer's `use` statements: `use core:io;` gives `core.io.`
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

---Whether a name includes its package (`core.io.Url`)
---@param name string
---@return boolean
function M.is_qualified(name) return name:match('^[^(]*'):find('.', 1, true) ~= nil end

---A member signature without its object parameter
---@param signature string
---@return string
local function without_this(signature) return (signature:gsub('%(([^,()]*),?%s*', '(', 1)) end

---The names in Storm's reply to `complete-name`, sorted
---@param reply any[]?
---@return string[]
function M.filter_names(reply)
    local names = {}
    for _, name in ipairs(reply or {}) do
        -- NOTE(workaround): Storm also lists anonymous names (`@ 0`, e.g. grammar
        -- productions without a name), which can't be typed
        if type(name) == 'string' and not name:match('^[^(]*'):find('@ %d') then table.insert(names, name) end
    end
    table.sort(names)
    return names
end

---Names that Storm suggests for `query` (in Storm's notation)
---@param query string
---@param context string the package directory, see Complete.context
---@param ask storm-mode.names.ask
---@return string[]
function M.names(query, context, ask) return M.filter_names(ask({ sym 'complete-name', query, context })) end

---Completions for `query`, also in each used package. If nothing matches
---`x.y`, the members every object has.
---@param query string
---@param scope storm-mode.names.scope
---@param ask storm-mode.names.ask
---@return string[]
local function lookup(query, scope, ask)
    local context = scope.context
    local names, seen = M.names(query, context, ask), {}
    for _, name in ipairs(names) do
        seen[name] = true
    end
    if query ~= '' and not M.is_qualified(query) then
        for _, prefix in ipairs(scope.prefixes) do
            for _, name in ipairs(M.names(prefix .. query, context, ask)) do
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
        for _, name in ipairs(M.names('core.Object.' .. member, context, ask)) do
            local rest = name:match('^core%.Object%.(.*)$')
            if rest and rest:match('^[%a_]') and not rest:match('^__') then
                table.insert(names, object .. '.' .. without_this(rest))
            end
        end
    end
    table.sort(names)
    return names
end

---Completions for `query` as typed, in its notation
---@param query string
---@param scope storm-mode.names.scope
---@param ask storm-mode.names.ask
---@return string[]
function M.complete(query, scope, ask)
    if not query:find(':', 1, true) then return lookup(query, scope, ask) end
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
    end, lookup(M.to_storm(query), scope, ask))
end

---Storm's documentation for exactly `name`: one entry per match (overloads),
---`(name params notes visibility body pos refs)`
---@param name string
---@param context string
---@param ask storm-mode.names.ask
---@return any[]? docs nil on error
---@return string? err
function M.documentation(name, context, ask)
    -- NOTE(workaround): Storm's completion writes reference parameters as `T&`,
    -- which its `documentation` can't parse (it replies nothing); without the
    -- `&` it finds them. Operators like `&=` keep theirs.
    name = name:gsub('&([,)])', '%1')
    local reply, err = ask({ sym 'documentation', name, context })
    if reply == nil then return nil, err end
    local docs = reply[1]
    if type(docs) ~= 'table' then
        return {} -- no such name
    end
    return docs
end

---Whether a documentation entry is a function (it has a `->` note)
---@param doc any[]
---@return boolean
function M.is_function(doc)
    if type(doc[3]) ~= 'table' then return false end
    for _, note in ipairs(doc[3]) do
        if type(note) == 'table' and note[1] == '->' then return true end
    end
    return false
end

---Documentation for a name as written in a file, also looked up in `prefixes`
---@param name string
---@param scope storm-mode.names.scope
---@param ask storm-mode.names.ask
---@param exact? boolean only `name`, not the functions completion finds for it
---@return any[]? docs nil on error
---@return string? err
function M.docs(name, scope, ask, exact)
    local context = scope.context
    local candidates = { name }
    if not M.is_qualified(name) then
        for _, prefix in ipairs(scope.prefixes) do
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
        local docs, err = M.documentation(candidate, context, ask)
        if docs == nil then
            if i == 1 then return nil, err end
            docs = {}
        end
        if not exact and #docs == 0 and not candidate:find('(', 1, true) then
            -- Functions are found with their parameters: through completion
            for _, full in ipairs(M.names(candidate, context, ask)) do
                if full:match('^[^(]*') == candidate and full ~= candidate then
                    add(M.documentation(full, context, ask) or {})
                end
            end
        end
        add(docs)
    end
    return result
end

---@param bufnr integer
---@return storm-mode.names.scope
function M.scope(bufnr)
    return { context = require('storm-mode.complete').context(bufnr), prefixes = M.use_prefixes(bufnr) }
end

---M.docs for a name in a buffer; {} on error
---@param name string
---@param bufnr integer
---@param ask storm-mode.names.ask
---@return any[]
function M.lookup(name, bufnr, ask) return M.docs(name, M.scope(bufnr), ask) or {} end

return M
