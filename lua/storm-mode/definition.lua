-- Where a name is defined (textDocument/definition)
local M = {}

local Names = require('storm-mode.names')
local Protocol = require('storm-mode.protocol')

---Positions in Storm's C++ code start with this
local CPP_SOURCE = 'source for compiler:'

---Where `name` (as written in `bufnr`) is defined
---@param name string
---@param bufnr integer
---@param ask storm-mode.names.ask
---@return lsp.Location[] locations definitions in files that can be opened
---@return string[] cpp headers of definitions in Storm's C++ code
function M.locations(name, bufnr, ask)
    local locations, cpp = {}, {}
    for _, doc in ipairs(Names.lookup(name, bufnr, ask)) do
        local pos = doc[6] -- (file start end), in characters
        if type(pos) == 'table' and type(pos[1]) == 'string' and type(pos[2]) == 'number' then
            local lines = not vim.startswith(pos[1], CPP_SOURCE) and Protocol.file_lines(pos[1])
            if vim.startswith(pos[1], CPP_SOURCE) then
                table.insert(cpp, pos[1]:sub(#CPP_SOURCE + 1))
            elseif lines then
                local lnum, col = Protocol.char_pos(lines, pos[2])
                local position =
                    { line = lnum - 1, character = vim.str_utfindex(lines[lnum] or '', 'utf-32', col - 1, false) }
                table.insert(
                    locations,
                    { uri = vim.uri_from_fname(pos[1]), range = { start = position, ['end'] = position } }
                )
            end
        end
    end
    return locations, cpp
end

return M
