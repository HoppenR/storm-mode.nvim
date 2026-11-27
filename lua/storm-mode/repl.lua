---The REPL buffer (`:Storm repl`): a prompt buffer for Storm's Basic Storm REPL.
---Storm keeps one REPL per process, so there is one buffer, tied to the running
---Storm: it's cleared when a new Storm process starts.
local M = {}

local Lsp = require('storm-mode.lsp')
local Output = require('storm-mode.output')

local function interactive() return require('storm-mode.interactive') end
local function prompt() return interactive().REPL .. '> ' end

---@class storm-mode.repl.state
---@field buf integer?
---@field source integer? the buffer :Storm repl was used from (package context)
---@field history string[]
---@field index integer position in history while recalling
---@field pending string output that doesn't end in a newline yet
---@field stale boolean Storm stopped: the buffer shows a REPL that is gone
local state = { history = {}, index = 1, pending = '', stale = false }

---@return boolean
function M.exists() return state.buf ~= nil and vim.api.nvim_buf_is_valid(state.buf) end

---@return boolean
function M.visible() return M.exists() and #vim.fn.win_findbuf(state.buf) > 0 end

---@return integer?
function M.buf() return M.exists() and state.buf or nil end

---The buffer :Storm repl was used from, whose package names are looked up in
---@return integer?
function M.source()
    if state.source and vim.api.nvim_buf_is_valid(state.source) then return state.source end
end

---Insert lines above the prompt line, and keep windows showing it at the end
---@param lines string[]
local function insert(lines)
    if not M.exists() or #lines == 0 then return end
    local last = vim.api.nvim_buf_line_count(state.buf)
    vim.api.nvim_buf_set_lines(state.buf, last - 1, last - 1, false, lines)
    last = vim.api.nvim_buf_line_count(state.buf)
    for _, win in ipairs(vim.fn.win_findbuf(state.buf)) do
        local line = vim.api.nvim_buf_get_lines(state.buf, last - 1, last, false)[1]
        vim.api.nvim_win_set_cursor(win, { last, #line })
    end
end

local function flush_output()
    if state.pending ~= '' then insert({ state.pending }) end
    state.pending = ''
end

---Show an input that was evaluated elsewhere (:Storm eval)
---@param expr string
function M.add_input(expr)
    local lines = vim.split(expr, '\n', { plain = true })
    lines[1] = prompt() .. lines[1]
    insert(lines)
end

---Show output printed while evaluating
---@param chunk string
function M.add_output(chunk)
    local lines = vim.split(state.pending .. chunk:gsub('\r\n', '\n'), '\n', { plain = true })
    state.pending = table.remove(lines)
    insert(lines)
end

---Show the result of an evaluation, or its error
---@param result string?
---@param err string?
function M.add_result(result, err)
    flush_output()
    if result then
        insert(vim.split('=> ' .. result, '\n', { plain = true }))
    else
        insert(vim.split(Output.trim(err or 'eval failed'), '\n', { plain = true }))
    end
end

---Remove everything above the prompt line
function M.clear()
    if not M.exists() then return end
    local last = vim.api.nvim_buf_line_count(state.buf)
    vim.api.nvim_buf_set_lines(state.buf, 0, last - 1, false, {})
    state.pending = ''
end

---Evaluate input typed at the prompt
---@param text string
local function on_submit(text)
    if vim.trim(text) == '' then return end
    table.insert(state.history, text)
    state.index = #state.history + 1
    if vim.trim(text) == 'exit' then
        M.reset()
        return
    end
    local source = state.source
    if source and not vim.api.nvim_buf_is_valid(source) then source = nil end
    interactive().evaluate(text, { bufnr = source, on_output = M.add_output, on_done = M.add_result })
end

---Replace the input with an earlier or later one from the history
---@param delta integer
local function recall(delta)
    if #state.history == 0 then return end
    state.index = math.max(1, math.min(#state.history + 1, state.index + delta))
    local text = prompt() .. (state.history[state.index] or '')
    local last = vim.api.nvim_buf_line_count(state.buf)
    vim.api.nvim_buf_set_lines(state.buf, last - 1, last, false, { text })
    vim.api.nvim_win_set_cursor(0, { last, #text })
end

---@return integer buf
local function create()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.bo[buf].buftype = 'prompt'
    vim.bo[buf].bufhidden = 'hide'
    vim.bo[buf].swapfile = false
    vim.api.nvim_buf_set_name(buf, 'Storm REPL')
    vim.fn.prompt_setprompt(buf, prompt())
    vim.fn.prompt_setcallback(buf, on_submit)
    -- Storm names complete here too, like in storm-mode buffers
    vim.api.nvim_buf_call(buf, function() vim.opt_local.complete:prepend(require('storm-mode.complete').SOURCE) end)
    vim.api.nvim_create_autocmd('CompleteDone', {
        buffer = buf,
        callback = function() require('storm-mode.complete').on_complete_done() end,
    })
    vim.keymap.set('i', '<Up>', function() recall(-1) end, { buffer = buf, desc = 'Storm REPL: earlier input' })
    vim.keymap.set('i', '<Down>', function() recall(1) end, { buffer = buf, desc = 'Storm REPL: later input' })
    return buf
end

---`:Storm repl`: open the REPL buffer in a split (or go to it), with the package
---of the current buffer as the context for names
function M.open()
    local current = vim.api.nvim_get_current_buf()
    if current ~= state.buf then state.source = current end
    if not M.exists() then
        state.buf = create()
        state.stale = false
    end
    local win = vim.fn.win_findbuf(state.buf)[1]
    if win then
        vim.api.nvim_set_current_win(win)
    else
        vim.api.nvim_open_win(state.buf, true, { split = 'below', height = 12 })
    end
    vim.cmd.startinsert({ bang = true })
end

---`:Storm repl reset`: start over with a new REPL (Storm keeps running) and
---clear the buffer
function M.reset()
    if Lsp.is_running() then
        interactive().evaluate('exit', { on_output = function() end, on_done = function() end })
    end
    M.clear()
    if M.exists() then
        vim.api.nvim_buf_set_lines(state.buf, -2, -1, false, { prompt() }) -- and the input
    end
    state.index = #state.history + 1
end

-- Tied to the Storm process: its REPL is gone when it stops
local augroup = vim.api.nvim_create_augroup('StormModeRepl', { clear = true })
vim.api.nvim_create_autocmd('User', {
    group = augroup,
    pattern = 'StormStopped',
    callback = function()
        if not M.exists() then return end
        flush_output()
        insert({ '-- Storm stopped; the REPL starts over with the next Storm --' })
        state.stale = true
    end,
})
Lsp.on_start(function()
    if state.stale then
        M.clear()
        state.stale = false
    end
end)

return M
