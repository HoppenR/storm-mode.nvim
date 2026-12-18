-- Showing Storm's output with `nvim_echo` and `vim.notify`, and our windows
local M = {}

---Show `buf` in a new window as :sbuffer does ('splitbelow', 'splitright'),
---with the command's modifiers (:vertical, :aboveleft, :tab, ...) if it has
---any, else `default`
---@param buf integer
---@param smods? vim.api.keyset.cmd_mods the command's (`opts.smods`)
---@param default vim.api.keyset.cmd_mods
---@return integer win
---@return vim.api.keyset.cmd_mods mods the modifiers used
function M.open_window(buf, smods, default)
    local given = smods ~= nil
        and ((smods.split or '') ~= '' or smods.vertical or smods.horizontal or (smods.tab or -1) >= 0)
    local mods = given and smods or default
    vim.cmd.sbuffer({ args = { tostring(buf) }, mods = mods })
    return vim.api.nvim_get_current_win(), mods
end

---Strip trailing newlines and normalize line endings
---@param text string
---@return string
function M.trim(text) return (text:gsub('\r\n', '\n'):gsub('\n+$', '')) end

---@class storm-mode.output.echo_opts
---@field hl? string highlight group
---@field kind? string message kind (see :h ui-messages), e.g. 'list_cmd' for long command output

---Print text in the message area, and add it to |:messages|
---@param text string
---@param opts? storm-mode.output.echo_opts
function M.echo(text, opts)
    opts = opts or {}
    text = M.trim(text)
    if text:match('^%s*$') then return end
    vim.api.nvim_echo({ { text, opts.hl } }, true, { kind = opts.kind })
end

---Show a notification, prefixed with "Storm: "
---@param text string
---@param level? integer vim.log.levels, default INFO
function M.notify(text, level)
    text = M.trim(text)
    if text:match('^%s*$') then return end
    vim.notify('Storm: ' .. text, level or vim.log.levels.INFO)
end

---Milliseconds within which streamed lines are shown together
local BATCH_MS = 50

---Collects streamed output and hands it on in blocks of whole lines
---@class storm-mode.output.stream
---@field private partial string text after the last newline
---@field private pending string[] whole lines not handed on yet
---@field private scheduled boolean
---@field private on_block fun(block: string)
local Stream = {}
Stream.__index = Stream

---@param on_block fun(block: string) gets one or more lines, joined by newlines
---@return storm-mode.output.stream
function M.stream(on_block)
    return setmetatable({ partial = '', pending = {}, scheduled = false, on_block = on_block }, Stream)
end

---@private
function Stream:emit()
    if #self.pending == 0 then return end
    local block = table.concat(self.pending, '\n')
    self.pending = {}
    self.on_block(block)
end

---@param chunk string
function Stream:push(chunk)
    local text = self.partial .. chunk:gsub('\r\n', '\n')
    local last = 1
    for line, stop in text:gmatch('([^\n]*)\n()') do
        table.insert(self.pending, line)
        last = stop
    end
    self.partial = text:sub(last)
    if #self.pending > 0 and not self.scheduled then
        self.scheduled = true
        vim.defer_fn(function()
            self.scheduled = false
            self:emit()
        end, BATCH_MS)
    end
end

---Hand on everything now, including a last line without a newline
function Stream:flush()
    if self.partial ~= '' then
        table.insert(self.pending, self.partial)
        self.partial = ''
    end
    self:emit()
end

return M
