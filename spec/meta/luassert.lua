-- For lua-language-server: under busted, the global assert is luassert. Its
-- types lack the optional message of each assertion, and have optional
-- arguments as required; these definitions add to them
---@meta

---@type luassert
assert = nil

---@class luassert.internal
local internal = {}

---@param value any
---@param message? string
function internal.True(value, message) end

---@param value any
---@param message? string
function internal.False(value, message) end

---@param value any
---@param message? string
function internal.Nil(value, message) end

---@param pattern string
---@param actual string
---@param message? string
function internal.matches(pattern, actual, message) end

---@class luassert.match
local match = {}

---@param pattern string
---@param init? integer
---@param plain? boolean
---@return boolean
function match.Matches(pattern, init, plain) end
