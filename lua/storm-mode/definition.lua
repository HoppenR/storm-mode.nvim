---Go to definition: 'tagfunc' (<C-]>, :tag, the tag stack) and `gd`, from the
---source positions in Storm's documentation
local M = {}

local Complete = require('storm-mode.complete')
local Names = require('storm-mode.names')

---Positions in Storm's own (C++) code start with this, followed by the header
local CPP_SOURCE = 'source for compiler:'

---@class storm-mode.definition.location
---@field file string
---@field offset integer character offset (0-based) in the file

---Where `name` (as written in `bufnr`) is defined
---@param name string
---@param bufnr integer
---@return storm-mode.definition.location[] files definitions that can be opened
---@return string[] cpp headers of definitions in Storm's C++ code
function M.locations(name, bufnr)
    local docs = Names.docs(name, Complete.context(bufnr), Names.use_prefixes(bufnr)) or {}
    local files, cpp = {}, {}
    for _, doc in ipairs(docs) do
        local pos = doc[6]
        if type(pos) == 'table' and type(pos[1]) == 'string' and type(pos[2]) == 'number' then
            if vim.startswith(pos[1], CPP_SOURCE) then
                table.insert(cpp, pos[1]:sub(#CPP_SOURCE + 1))
            elseif vim.fn.filereadable(pos[1]) == 1 then
                table.insert(files, { file = pos[1], offset = pos[2] })
            end
        end
    end
    return files, cpp
end

---Line and column of a character offset in a file (from its buffer if loaded)
---@param file string
---@param offset integer
---@return integer row 1-based
---@return integer col 1-based byte column
function M.position(file, offset)
    local buf = vim.fn.bufnr(file)
    local lines = (buf ~= -1 and vim.api.nvim_buf_is_loaded(buf)) and vim.api.nvim_buf_get_lines(buf, 0, -1, false)
        or vim.fn.readfile(file)
    local remaining = offset
    for i, line in ipairs(lines) do
        local chars = vim.str_utfindex(line, 'utf-32')
        if remaining <= chars then return i, vim.str_byteindex(line, 'utf-32', remaining, false) + 1 end
        remaining = remaining - chars - 1 -- and the newline
    end
    return math.max(#lines, 1), 1
end

---'tagfunc' for storm-mode buffers: <C-]> (the name under the cursor, with
---dots), :tag {name}, :tselect for overloads. Falls back to tags files when
---Storm doesn't know the name.
---@param pattern string
---@param flags string
---@return table[]|vim.NIL
function M.tagfunc(pattern, flags)
    if flags:find('i', 1, true) then
        return vim.NIL -- completing tags in insert mode: not Storm names
    end
    local bufnr = vim.api.nvim_get_current_buf()
    local name = pattern
    if flags:find('c', 1, true) then name = Complete.name_at_cursor() or pattern end
    local files = M.locations(name, bufnr)
    if #files == 0 then return vim.NIL end
    local tags = {}
    for _, loc in ipairs(files) do
        local row, col = M.position(loc.file, loc.offset)
        table.insert(
            tags,
            { name = pattern, filename = loc.file, cmd = string.format('call cursor(%d, %d)', row, col) }
        )
    end
    return tags
end

---`gd`: jump to the definition of the name under the cursor (choosing among
---overloads), or use Vim's `gd` (local declarations, which Storm can't find)
function M.goto_definition()
    local bufnr = vim.api.nvim_get_current_buf()
    local name = Complete.name_at_cursor()
    if name ~= nil then
        local files, cpp = M.locations(name, bufnr)
        if #files > 0 then
            vim.cmd.tjump(vim.fn.escape(name, ' |'))
            return
        end
        if #cpp > 0 then
            vim.notify(string.format("Storm: %s is defined in Storm's C++ source (%s)", name, cpp[1]))
            return
        end
    end
    vim.cmd('normal! gd')
end

return M
