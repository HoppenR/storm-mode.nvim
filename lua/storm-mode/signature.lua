-- Signature help (textDocument/signatureHelp): the call around the cursor and
-- the signatures of its overloads
local M = {}

local Names = require('storm-mode.names')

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

---The call that `text` (up to the cursor) ends inside: its name and argument
---number. Strings and comments are skipped.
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
    local name = text:sub(1, open.pos - 1):match('([%a_][%w_.:]*)%s*$')
    if name == nil or KEYWORDS[name] then return nil end
    return name, open.commas + 1, open.pos
end

---The overloads in `docs` that are functions, as LSP SignatureInformation.
---Parameters are byte ranges of the label, without `this`.
---@param docs any[] documentation entries
---@return lsp.SignatureInformation[]
function M.signatures(docs)
    local signatures = {}
    for _, doc in ipairs(docs) do
        if type(doc[1]) == 'string' and Names.is_function(doc) then
            local label, parameters = doc[1] .. '(', {}
            for _, param in ipairs(type(doc[2]) == 'table' and doc[2] or {}) do
                if type(param) == 'table' and param[1] ~= 'this' then
                    local text = type(param[2]) == 'string' and param[2] or 'void'
                    if type(param[1]) == 'string' and param[1] ~= '' then text = text .. ' ' .. param[1] end
                    if #parameters > 0 then label = label .. ', ' end
                    table.insert(parameters, { label = { #label, #label + #text } })
                    label = label .. text
                end
            end
            table.insert(signatures, { label = label .. ')', parameters = parameters })
        end
    end
    return signatures
end

---Signature help for the call that `text` (up to the cursor) ends inside
---@param text string
---@param lookup fun(name: string): any[] documentation for a name (see Names.lookup)
---@return lsp.SignatureHelp?
function M.help(text, lookup)
    local name, argument = M.find_call(text)
    if name == nil then return nil end
    local signatures = M.signatures(lookup(Names.to_storm(name)))
    if #signatures == 0 then return nil end
    -- The first overload that has the argument being typed
    local active = 0
    for i, signature in ipairs(signatures) do
        if #signature.parameters >= argument then
            active = i - 1
            break
        end
    end
    return { signatures = signatures, activeSignature = active, activeParameter = argument - 1 }
end

return M
