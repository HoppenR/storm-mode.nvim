-- :Storm debug tree: Storm's syntax tree in a split beside the source, like
-- :InspectTree: the node under either cursor is shown in the other window
local Protocol = require('storm-mode.protocol')

local M = {}

local ns = vim.api.nvim_create_namespace('storm-mode.tree')

---Width of the split
local WIDTH = 60

---@class storm-mode.tree.range
---@field start integer character offset in Storm's text
---@field stop integer exclusive
---@field node? boolean the line that starts a node (`47 -> {` or `4 -> 'void'`)
---@field children? boolean the node has children (`47 -> {`)
---@field closing? boolean the line that ends a node (`}`)

---The source range of the node on each line of Storm's dump. Each node starts
---with its length (`47 -> {`), children in order, each tree with its `Range:`
---@param lines string[]
---@return table<integer, storm-mode.tree.range> by line number
function M.parse(lines)
    local ranges, stack, pending = {}, {}, nil
    for lnum, line in ipairs(lines) do
        local top = stack[#stack]
        local a, b = line:match('^Range: %((%d+) %- (%d+)%)')
        local len, rest = line:match('^%s*(%d+) %-> (.)')
        if a then
            pending = { start = tonumber(a), stop = tonumber(b) }
        elseif pending and line:match('^%s*{%s*$') then
            stack[#stack + 1] = { start = pending.start, stop = pending.stop, at = pending.start }
            ranges[lnum] = { start = pending.start, stop = pending.stop, node = true, children = true }
            pending = nil
        elseif len and top then
            local start = top.at
            top.at = top.at + tonumber(len)
            ranges[lnum] = { start = start, stop = top.at, node = true, children = rest == '{' }
            if rest == '{' then stack[#stack + 1] = { start = start, stop = top.at, at = start } end
        elseif top then
            local closing = line:match('^%s*}') ~= nil
            ranges[lnum] = { start = top.start, stop = top.stop, closing = closing }
            if closing then stack[#stack] = nil end
        end
    end
    return ranges
end

---The line of the innermost node (a leaf if any) around a character offset
---(the last of equal ones is the innermost)
---@param ranges table<integer, storm-mode.tree.range>
---@param offset integer
---@return integer?
function M.line_at(ranges, offset)
    local best, size
    for lnum, r in pairs(ranges) do
        if r.node and r.start <= offset and offset < r.stop then
            local s = r.stop - r.start
            if not size or s < size or (s == size and lnum > best) then
                best, size = lnum, s
            end
        end
    end
    return best
end

---Character offset of a (1-based row, 0-based byte column) in `lines`
---@param lines string[]
---@param row integer
---@param col integer
---@return integer
local function offset_of(lines, row, col)
    local offset = 0
    for i = 1, row - 1 do
        offset = offset + vim.str_utfindex(lines[i], 'utf-32') + 1
    end
    local line = lines[row] or ''
    return offset + vim.str_utfindex(line, 'utf-32', math.min(col, #line), false)
end

---The trees of Storm's dump without the rest (`Content of`, `Range:`, the
---separators and the size), indented with a tab per level, and the ranges of
---the nodes on them
---@param text string
---@return string[] lines
---@return table<integer, storm-mode.tree.range> ranges
---@return string? size `765 kB`
local function prepare(text)
    local dump = vim.split((text:gsub('\r\n', '\n'):gsub('\n+$', '')), '\n', { plain = true })
    local dump_ranges = M.parse(dump)
    local lines, ranges, size = {}, {}, nil
    for i, line in ipairs(dump) do
        size = size or line:match('^Syntax tree size: (.*)')
        -- Every line of a tree has a range, the rest doesn't
        if dump_ranges[i] then
            local spaces = #line:match('^ *')
            lines[#lines + 1] = string.rep('\t', math.floor(spaces / 4)) .. line:sub(spaces + 1)
            ranges[#lines] = dump_ranges[i]
        end
    end
    return lines, ranges, size
end

---Scroll a window as little as possible to show lines first..last, or at
---least `first` (`last` if `at_end`); its cursor moves only if it would leave
---the view
---@param win integer
---@param first integer
---@param last integer
---@param at_end? boolean
local function reveal(win, first, last, at_end)
    local top, bottom = vim.fn.line('w0', win), vim.fn.line('w$', win)
    local height = vim.api.nvim_win_get_height(win)
    local new_top
    if at_end then
        if last >= top and last <= bottom then return end
        new_top = last > bottom and top + (last - bottom) or math.max(first, last - height + 1)
    elseif first < top then
        new_top = first
    elseif last > bottom then
        new_top = math.min(first, top + (last - bottom))
    else
        return
    end
    vim.api.nvim_win_call(win, function()
        local so = math.min(vim.wo.scrolloff, math.floor((height - 1) / 2))
        local view = vim.fn.winsaveview()
        local function scroll_to(t)
            local lnum = math.max(t + so, math.min(view.lnum, t + height - 1 - so))
            vim.fn.winrestview({ topline = t, lnum = lnum, col = lnum == view.lnum and view.col or 0 })
        end
        scroll_to(new_top)
        -- Wrapped lines take more rows: down further, but keep `first` shown
        while vim.fn.line('w$') < last and (at_end or new_top < first) do
            new_top = new_top + 1
            scroll_to(new_top)
        end
    end)
end

---Highlight a range of Storm's text in the source, and scroll to show it
---@param source integer
---@param range storm-mode.tree.range?
local function highlight(source, range)
    vim.api.nvim_buf_clear_namespace(source, ns, 0, -1)
    if not range or range.stop <= range.start then return end
    local lines = vim.api.nvim_buf_get_lines(source, 0, -1, false)
    local lnum, col = Protocol.char_pos(lines, range.start)
    local end_lnum, end_col = Protocol.char_pos(lines, range.stop)
    -- Past the end (the file's last newline): the end of the last line
    if end_lnum < lnum or (end_lnum == lnum and end_col < col) then
        end_lnum, end_col = #lines, #lines[#lines] + 1
    end
    vim.api.nvim_buf_set_extmark(source, ns, lnum - 1, col - 1, {
        end_row = end_lnum - 1,
        end_col = end_col - 1,
        hl_group = 'Visual',
        strict = false,
    })
    local win = vim.fn.win_findbuf(source)[1]
    -- A range ending at a line's start ends with the line before, unless it's
    -- the last line (the end of the file)
    local last = (end_col == 1 and end_lnum > lnum and end_lnum < #lines) and end_lnum - 1 or end_lnum
    if win then reveal(win, lnum, last, range.closing) end
end

---Show Storm's syntax tree of `source` in a split beside it. It follows the
---source's cursor, is fetched again after edits, and closes with the source
---@param text string
---@param source integer
---@param fetch fun(on_text: fun(text: string)) Storm's tree of `source`, again
function M.show(text, source, fetch)
    local old = vim.b[source].storm_tree_win
    if old and vim.api.nvim_win_is_valid(old) then vim.api.nvim_win_close(old, true) end

    local source_win = vim.api.nvim_get_current_win()
    local lines, ranges, size = prepare(text)
    local buf = vim.api.nvim_create_buf(false, true)

    ---`Storm tree: concat.bs (765 kB)`
    local function set_name()
        local name = 'Storm tree: ' .. vim.fn.fnamemodify(vim.api.nvim_buf_get_name(source), ':t')
        pcall(vim.api.nvim_buf_set_name, buf, name .. (size and (' (' .. size .. ')') or ''))
    end
    vim.bo[buf].bufhidden = 'wipe'
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.bo[buf].modifiable = false
    vim.bo[buf].filetype = 'stormtree'
    -- A tab per level, shown 1 wide; a fold per level
    vim.bo[buf].tabstop = 1
    vim.bo[buf].shiftwidth = 0
    set_name()

    local win = vim.api.nvim_open_win(buf, true, { split = 'right', width = WIDTH })
    vim.b[source].storm_tree_win = win
    vim.wo[win][0].foldmethod = 'indent'
    vim.wo[win][0].foldlevel = 99
    vim.wo[win][0].wrap = false
    vim.wo[win][0].scrolloff = 5
    vim.wo[win][0].cursorline = true

    ---The tree's cursor to the node at the source's cursor
    local function follow_source()
        local swin = vim.fn.win_findbuf(source)[1]
        if not swin or not vim.api.nvim_win_is_valid(win) then return end
        local cursor = vim.api.nvim_win_get_cursor(swin)
        local offset = offset_of(vim.api.nvim_buf_get_lines(source, 0, -1, false), cursor[1], cursor[2])
        local lnum = M.line_at(ranges, offset)
        if not lnum then return end
        vim.api.nvim_win_set_cursor(win, { lnum, 0 })
        vim.api.nvim_win_call(win, function() vim.cmd('normal! zv') end)
    end

    local group = vim.api.nvim_create_augroup('storm-mode.tree.' .. buf, { clear = true })
    vim.api.nvim_create_autocmd('CursorMoved', {
        group = group,
        buffer = buf,
        callback = function() highlight(source, ranges[vim.fn.line('.')]) end,
    })
    vim.api.nvim_create_autocmd('BufLeave', {
        group = group,
        buffer = buf,
        callback = function() vim.api.nvim_buf_clear_namespace(source, ns, 0, -1) end,
    })
    vim.api.nvim_create_autocmd('CursorMoved', { group = group, buffer = source, callback = follow_source })
    vim.api.nvim_create_autocmd({ 'TextChanged', 'InsertLeave' }, {
        group = group,
        buffer = source,
        callback = function()
            fetch(function(new)
                if not vim.api.nvim_buf_is_valid(buf) then return end
                lines, ranges, size = prepare(new)
                set_name()
                vim.bo[buf].modifiable = true
                vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
                vim.bo[buf].modifiable = false
                follow_source()
            end)
        end,
    })
    vim.api.nvim_create_autocmd({ 'BufHidden', 'BufUnload' }, {
        group = group,
        buffer = source,
        callback = function()
            -- Not while the source is still shown in another window
            if #vim.fn.win_findbuf(source) > 1 then return end
            if vim.api.nvim_win_is_valid(win) and #vim.api.nvim_list_wins() > 1 then
                vim.api.nvim_win_close(win, true)
            end
        end,
    })
    vim.api.nvim_create_autocmd('BufWipeout', {
        group = group,
        buffer = buf,
        callback = function()
            vim.api.nvim_del_augroup_by_id(group)
            if vim.api.nvim_buf_is_valid(source) then vim.api.nvim_buf_clear_namespace(source, ns, 0, -1) end
        end,
    })

    vim.keymap.set('n', 'q', '<Cmd>close<CR>', { buffer = buf, nowait = true, desc = 'Storm: close the tree' })
    vim.keymap.set('n', '<CR>', function()
        local range = ranges[vim.fn.line('.')]
        if not range then return end
        -- The window it was opened from, else any showing the source
        local target = vim.fn.win_findbuf(source)[1]
        if vim.api.nvim_win_is_valid(source_win) and vim.api.nvim_win_get_buf(source_win) == source then
            target = source_win
        end
        if not target then return end
        local lnum, col = Protocol.char_pos(vim.api.nvim_buf_get_lines(source, 0, -1, false), range.start)
        vim.api.nvim_set_current_win(target)
        vim.api.nvim_win_set_cursor(target, { lnum, col - 1 })
    end, { buffer = buf, nowait = true, desc = 'Storm: go to the node in the source' })

    follow_source()
end

return M
