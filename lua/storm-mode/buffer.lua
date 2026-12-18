-- Buffers attached to Storm: indentation and the cursor position (LspAttach)
local M = {}

local Lsp = require('storm-mode.lsp')
local Output = require('storm-mode.output')

local augroup = vim.api.nvim_create_augroup('StormMode', { clear = true })
---Where Storm thinks the cursor is (byte offset): sent with `point`, or the last edit
---@type table<integer, integer>
local last_point = {}
---The current edit listener per buffer (older ones ignore changes)
---@type table<integer, table>
local listener = {}
local POINT_DISTANCE = 500
local INDENT_TIMEOUT_MS = 500

---@param bufnr integer
---@return integer
local function cursor_byte(bufnr)
    local win = vim.api.nvim_get_current_buf() == bufnr and 0 or vim.fn.bufwinid(bufnr)
    if win == -1 then return 0 end
    local cursor = vim.api.nvim_win_get_cursor(win)
    return vim.api.nvim_buf_get_offset(bufnr, cursor[1] - 1) + cursor[2]
end

---Listen for edits: Storm takes an edit as the cursor position
---@param bufnr integer
local function listen(bufnr)
    local token = {}
    listener[bufnr] = token
    vim.api.nvim_buf_attach(bufnr, false, {
        on_bytes = function(_, b, _, _, _, byte_offset)
            if listener[b] ~= token then return true end
            last_point[b] = byte_offset
        end,
    })
end

---@param bufnr integer
local function text_document(bufnr) return { uri = vim.uri_from_bufnr(bufnr) } end

---Whether a buffer is attached to Storm
---@param bufnr integer
---@return boolean
local function attached(bufnr)
    local client = Lsp.client(bufnr)
    return client ~= nil and vim.lsp.buf_is_attached(bufnr, client.id)
end

local INDENTEXPR = "v:lua.require'storm-mode.buffer'.indentexpr()"

---LspAttach: Storm's 'indentexpr' (unless one is set, like vim.lsp's
---'omnifunc'), and telling Storm where the cursor is
---@param bufnr integer
function M.attach(bufnr)
    if vim.bo[bufnr].indentexpr == '' then vim.bo[bufnr].indentexpr = INDENTEXPR end
    vim.api.nvim_clear_autocmds({ group = augroup, buffer = bufnr })
    vim.api.nvim_create_autocmd('CursorMoved', { buffer = bufnr, group = augroup, callback = M.auto_update_cursor })
    listen(bufnr)
    last_point[bufnr] = cursor_byte(bufnr) -- sent with the document
end

---LspDetach: undo M.attach
---@param bufnr integer
function M.detach(bufnr)
    if vim.bo[bufnr].indentexpr == INDENTEXPR then vim.bo[bufnr].indentexpr = '' end
    vim.api.nvim_clear_autocmds({ group = augroup, buffer = bufnr })
    last_point[bufnr] = nil
    listener[bufnr] = nil
end

---CursorMoved: tell Storm when the cursor has moved far
---@param opts vim.api.keyset.create_autocmd.callback_args
function M.auto_update_cursor(opts)
    local bufnr = opts.buf
    local pos = cursor_byte(bufnr)
    -- Storm only needs a rough position
    if last_point[bufnr] and math.abs(pos - last_point[bufnr]) <= POINT_DISTANCE then return end
    last_point[bufnr] = pos
    local position = vim.lsp.util.make_position_params(0, 'utf-32').position
    Lsp.notify(bufnr, 'storm/point', { textDocument = text_document(bufnr), position = position })
end

---Storm's id for a buffer attached to it
---@param bufnr integer
---@return integer?
function M.storm_id(bufnr) return attached(bufnr) and bufnr or nil end

---Whether a buffer has a Storm (the REPL buffer: its source's); if not, say why
---@param bufnr? integer default: the current buffer
---@return boolean
function M.require_mode(bufnr)
    bufnr = bufnr or vim.api.nvim_get_current_buf()
    if Lsp.client(bufnr) then return true end
    local msg = Lsp.is_storm_buffer(bufnr) and Lsp.NOT_RUNNING or 'not a Storm buffer, see :help storm-mode.filetypes'
    Output.notify(msg, vim.log.levels.WARN)
    return false
end

---Storm's debug text of a buffer
---@param bufnr integer
---@param kind 'tree'|'content'|'error'
---@param on_text fun(text: string)
local function fetch_debug(bufnr, kind, on_text)
    if not attached(bufnr) then return end
    Lsp.request(bufnr, 'storm/debug', { textDocument = text_document(bufnr), kind = kind }, function(r)
        if r then on_text(r.text) end
    end)
end

---@param kind 'tree'|'content'|'error'
---@param smods? vim.api.keyset.cmd_mods where the tree's window goes (see Output.open_window)
local function debug_request(kind, smods)
    local bufnr = vim.api.nvim_get_current_buf()
    if not attached(bufnr) then return end
    if kind == 'tree' then
        local function fetch(on_text) fetch_debug(bufnr, 'tree', on_text) end
        return fetch(function(text) require('storm-mode.tree').show(text, bufnr, fetch, smods) end)
    end
    fetch_debug(bufnr, kind, function(text) Output.echo(text, { kind = 'list_cmd' }) end)
end

---`:Storm debug error`
function M.debug_error() debug_request('error') end

---`:Storm debug tree`
---@param smods? vim.api.keyset.cmd_mods
function M.debug_tree(smods) debug_request('tree', smods) end

---`:Storm debug content`
function M.debug_content() debug_request('content') end

---'indentexpr': Storm's indentation for line v:lnum (see storm/indent in server.lua)
---@return integer
function M.indentexpr()
    local bufnr = vim.api.nvim_get_current_buf()
    local lnum = vim.v.lnum
    local line = vim.api.nvim_buf_get_lines(bufnr, lnum - 1, lnum, true)[1]
    -- -1 means "use 'autoindent'" (the previous line's indent), not "keep"
    local fallback = line:find('[^ \t]') and vim.fn.indent(lnum) or -1
    if not attached(bufnr) then return fallback end
    local params = { textDocument = text_document(bufnr), line = lnum - 1 }
    local reply = Lsp.request_sync(bufnr, 'storm/indent', params, INDENT_TIMEOUT_MS)
    if type(reply) ~= 'table' then return fallback end
    if reply.level then return reply.level * vim.fn.shiftwidth() end
    local text = vim.api.nvim_buf_get_lines(bufnr, reply.line, reply.line + 1, false)[1] or ''
    local col = vim.str_byteindex(text, 'utf-32', math.min(reply.character, vim.str_utfindex(text, 'utf-32')), false)
    return vim.fn.strdisplaywidth(text:sub(1, col))
end

return M
