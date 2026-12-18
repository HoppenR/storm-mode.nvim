-- Storm for the tests: STORM_COMPILER and STORM_ROOT, or the defaults (see README)

-- busted unloads the modules each spec file loaded. vim.lsp keeps its clients
-- in its modules: load them here, so that all files share them
for _, file in ipairs(vim.api.nvim_get_runtime_file('lua/vim/lsp/*.lua', true)) do
    pcall(require, 'vim.lsp.' .. vim.fn.fnamemodify(file, ':t:r'))
end
require('vim.lsp')

-- As installed: the runtime files (plugin/, ftplugin/, lsp/) and filetype plugins
vim.opt.rtp:prepend(vim.fn.getcwd())
vim.cmd('filetype plugin on')
vim.cmd('runtime plugin/storm-mode.lua')
-- Projects only by .storm: this repository's .git would make one of all test
-- files (and the flake check's copy has none)
vim.lsp.config('storm', { root_markers = { '.storm' } })

vim.lsp.config('storm', {
    settings = {
        storm = {
            compiler = os.getenv('STORM_COMPILER'), -- default: /usr/bin/storm
            root = os.getenv('STORM_ROOT'), -- default: /usr/lib/storm/
        },
    },
})

---Record vim.notify and nvim_echo calls (Storm's output) for assertions.
---Usage: `local out = StormTest.record()` ... `out.restore()`
---@class storm-mode.test.recording
---@field notifications {msg: string, level: integer}[]
---@field echoes {text: string, kind: string?}[]
---@field restore fun()
---@field text fun(): string everything echoed and notified, one entry per line
---@field find fun(pattern: string): boolean whether some output matches
---@field wait_for fun(pattern: string, ms?: integer): boolean

StormTest = {}

---Change Storm's settings (`settings.storm` of the vim.lsp config)
---@param settings table
function StormTest.settings(settings) vim.lsp.config('storm', { settings = { storm = settings } }) end

---How long tests wait for Storm; waits end once their condition holds
StormTest.TIMEOUT_MS = 15000

---@return storm-mode.test.recording
function StormTest.record()
    local rec = { notifications = {}, echoes = {} }
    local orig_notify, orig_echo = vim.notify, vim.api.nvim_echo
    -- Stubs, restored by rec.restore
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.notify = function(msg, level) table.insert(rec.notifications, { msg = msg, level = level }) end
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.api.nvim_echo = function(chunks, _, opts)
        local text = {}
        for _, chunk in ipairs(chunks) do
            table.insert(text, chunk[1])
        end
        table.insert(rec.echoes, { text = table.concat(text), kind = opts and opts.kind })
    end
    function rec.restore()
        vim.notify, vim.api.nvim_echo = orig_notify, orig_echo
    end
    function rec.text()
        local all = {}
        for _, e in ipairs(rec.echoes) do
            table.insert(all, e.text)
        end
        for _, n in ipairs(rec.notifications) do
            table.insert(all, n.msg)
        end
        return table.concat(all, '\n')
    end
    function rec.find(pattern) return rec.text():find(pattern) ~= nil end
    function rec.wait_for(pattern, ms)
        return vim.wait(ms or StormTest.TIMEOUT_MS, function() return rec.find(pattern) end, 20)
    end
    return rec
end

---The buffer's text as vim.lsp sends it
---@param bufnr integer
---@return string
function StormTest.buffer_text(bufnr) return table.concat(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), '\n') .. '\n' end

---Storm's own text of a Storm buffer, from its `debug` dump: each
---"Range: (a - b)" line is followed by b - a characters of the text
---@param bufnr integer
---@return string?
function StormTest.storm_text(bufnr)
    local params = { textDocument = { uri = vim.uri_from_bufnr(bufnr) }, kind = 'content' }
    local result = require('storm-mode.lsp').request_sync(bufnr, 'storm/debug', params, StormTest.TIMEOUT_MS)
    if not result then return nil end
    local dump = result.text
    local parts, pos = {}, 1
    while true do
        local _, e, a, b = dump:find('Range: %((%d+) %- (%d+)%)\n', pos)
        if not e then break end
        local bytes = vim.str_byteindex(dump:sub(e + 1), 'utf-32', tonumber(b) - tonumber(a), false)
        table.insert(parts, dump:sub(e + 1, e + bytes))
        pos = e + 1 + bytes
    end
    return table.concat(parts)
end

---The server's completion items for `text`, typed on a new last line of a
---Storm buffer (removed again)
---@param bufnr integer
---@param text string
---@return lsp.CompletionItem[]
function StormTest.completion(bufnr, text)
    local client = assert(require('storm-mode.lsp').client(bufnr))
    local last = vim.api.nvim_buf_line_count(bufnr)
    vim.api.nvim_buf_set_lines(bufnr, last, last, false, { text })
    local params = {
        textDocument = { uri = vim.uri_from_bufnr(bufnr) },
        position = { line = last, character = vim.str_utfindex(text, 'utf-32') },
    }
    local res = client:request_sync('textDocument/completion', params, 5000, bufnr)
    vim.api.nvim_buf_set_lines(bufnr, last, last + 1, false, {})
    return res and res.result and res.result.items or {}
end

---The server's result for a `textDocument/…` request at a position of a
---Storm buffer
---@param bufnr integer
---@param method string
---@param row integer 0-based
---@param col integer 0-based byte column
---@return any
function StormTest.request(bufnr, method, row, col)
    local client = assert(require('storm-mode.lsp').client(bufnr))
    local line = vim.api.nvim_buf_get_lines(bufnr, row, row + 1, false)[1] or ''
    local params = {
        textDocument = { uri = vim.uri_from_bufnr(bufnr) },
        position = { line = row, character = vim.str_utfindex(line, 'utf-32', col, false) },
    }
    local res = client:request_sync(method, params, 5000, bufnr)
    assert(res and not res.err, vim.inspect(res))
    return res.result
end

---Start Storm as users do (vim.lsp.enable), and wait until the open Storm
---buffers are attached
function StormTest.start()
    local Lsp = require('storm-mode.lsp')
    vim.lsp.enable(Lsp.NAME)
    vim.wait(StormTest.TIMEOUT_MS, function()
        for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
            local file = vim.api.nvim_buf_is_loaded(bufnr) and vim.bo[bufnr].buftype == ''
            if file and Lsp.is_storm_buffer(bufnr) and not Lsp.client(bufnr) then return false end
        end
        return true
    end, 20)
end

---Stop Storm (vim.lsp.enable(…, false)) and wait until it has exited
function StormTest.stop()
    local Lsp = require('storm-mode.lsp')
    vim.lsp.enable(Lsp.NAME, false)
    vim.wait(StormTest.TIMEOUT_MS, function() return not Lsp.is_running() end, 20)
end
