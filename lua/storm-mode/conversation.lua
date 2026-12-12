-- One conversation with a Storm process. Storm's messages have no request ids
-- and its text no command, but it handles one message at a time: replies of
-- one kind come in order, and a command's text comes before the reply to the
-- next message (a `supported` sentinel for commands without a reply). Code
-- that `run` and `repl-eval` start runs in a thread of its own, so its text
-- can come with later commands (:help storm-mode.limitations).

---@class storm-mode.conversation
---@field private write fun(message: storm-mode.sexp.list)
---@field private on_other fun(item: storm-mode.sexp.list|string)
---@field private waiting table<string, storm-mode.conversation.callback[]> by header
---@field private captures storm-mode.conversation.capture[] oldest first
---@field private line string Storm's text since its last newline
---@field private failed? string header of a message Storm failed to handle, until its error line
local M = {}
M.__index = M

local sym = require('storm-mode.protocol').sym

---@alias storm-mode.conversation.callback fun(args: any[]?, err: string?)

---@class storm-mode.conversation.capture_opts
---@field reply? boolean the command has a reply (e.g. repl-eval), which ends its text
---@field on_text? fun(chunk: string) called with text as it arrives
---@field on_done fun(text: string, reply: any[]?, err: string?) the text, and the reply if any

---@class storm-mode.conversation.capture
---@field opts storm-mode.conversation.capture_opts
---@field chunks string[]

---@param write fun(message: storm-mode.sexp.list) sends a message to Storm
---@param on_other fun(item: storm-mode.sexp.list|string) text that belongs to no command, and messages nobody waits for
---@return storm-mode.conversation
function M.new(write, on_other)
    return setmetatable({ write = write, on_other = on_other, waiting = {}, captures = {}, line = '' }, M)
end

---Send a message and wait for the reply with the same header
---@param message storm-mode.sexp.list
---@param callback storm-mode.conversation.callback the reply without its header, or nil and an error
function M:request(message, callback)
    local header = tostring(message[1])
    self.waiting[header] = self.waiting[header] or {}
    table.insert(self.waiting[header], callback)
    self.write(message)
end

---@param capture storm-mode.conversation.capture
---@param reply any[]?
---@param err string?
function M:finish(capture, reply, err)
    for i, c in ipairs(self.captures) do
        if c == capture then
            table.remove(self.captures, i)
            break
        end
    end
    capture.opts.on_done(table.concat(capture.chunks), reply, err)
end

---Send a message (or only the sentinel) and collect the text Storm prints
---while handling it
---@param message storm-mode.sexp.list?
---@param opts storm-mode.conversation.capture_opts
function M:capture(message, opts)
    local capture = { opts = opts, chunks = {} }
    table.insert(self.captures, capture)
    local function done(reply, err) self:finish(capture, opts.reply and reply or nil, err) end
    if opts.reply and message then return self:request(message, done) end
    if message then self.write(message) end
    self:request({ sym 'supported', 'bs' }, done)
end

---NOTE(workaround): Storm doesn't reply to a message it fails to handle: it
---prints `While processing (header ...):`, and the error on the next line.
---Fail the oldest request with that header, which is that message (Storm
---handles messages in order), so that later replies go to their requests.
---@private
---@param text string
function M:check_failure(text)
    local lines = vim.split(self.line .. text, '\n', { plain = true })
    self.line = table.remove(lines)
    for _, line in ipairs(lines) do
        local header = self.failed
        self.failed = nil
        local queue = header and self.waiting[header]
        if queue and #queue > 0 then
            table.remove(queue, 1)(nil, vim.trim(line))
        elseif not header then
            self.failed = line:match('^While processing %(([^%s)]+)')
        end
    end
end

---Handle what Storm said: a decoded message or a piece of text
---@param item storm-mode.sexp.list|string
function M:receive(item)
    if type(item) == 'string' then
        self:check_failure(item)
        local capture = self.captures[1]
        if not capture then return self.on_other(item) end
        table.insert(capture.chunks, item)
        if capture.opts.on_text then capture.opts.on_text(item) end
        return
    end
    local queue = self.waiting[tostring(item[1])]
    if not queue or #queue == 0 then return self.on_other(item) end
    table.remove(queue, 1)(vim.list_slice(item, 2))
end

---Fail every request and capture, e.g. because Storm exited; captures keep
---their text
---@param reason string
function M:fail(reason)
    local waiting = self.waiting
    self.waiting = {}
    for _, queue in pairs(waiting) do
        for _, callback in ipairs(queue) do
            callback(nil, reason)
        end
    end
end

return M
