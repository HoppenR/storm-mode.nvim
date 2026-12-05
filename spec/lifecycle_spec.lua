---@diagnostic disable: undefined-global, undefined-field, need-check-nil, param-type-mismatch, missing-parameter, duplicate-set-field, missing-fields
-- Starting, restarting and stopping Storm, and Storm crashing, with a Storm buffer
local Buffer = require('storm-mode.buffer')
local Lsp = require('storm-mode.lsp')

local function wait(cond, ms) return vim.wait(ms or StormTest.TIMEOUT_MS, cond, 20) end
---Kill Storm, as a crash would
local function crash() vim.uv.kill(Lsp.client().rpc.pid, 'sigkill') end

describe('Storm lifecycle', function()
    local bufnr

    ---Wait until the buffer is colored (`Int` on the first line)
    local function wait_colors()
        return wait(function() return #(vim.lsp.semantic_tokens.get_at_pos(bufnr, 0, 1) or {}) > 0 end)
    end

    ---Storm has the buffer's text
    local function assert_reopened()
        assert.is_true(wait(function() return StormTest.storm_text(bufnr) == StormTest.buffer_text(bufnr) end))
    end

    before_each(function()
        vim.cmd.edit('spec/test_data/small_source.bs')
        bufnr = vim.api.nvim_get_current_buf()
        StormTest.start()
        assert.is_true(wait_colors())
    end)

    after_each(function()
        StormTest.stop()
        wait(function() return not Lsp.is_running() end)
        vim.api.nvim_buf_delete(bufnr, { force = true })
    end)

    it("vim.lsp.enable('storm') attaches buffers of Storm's filetypes", function()
        local bs, md
        -- One finally: busted keeps only the last one given
        finally(function()
            vim.lsp.enable('storm', false)
            vim.cmd('silent! bwipeout! ' .. (bs or '') .. ' ' .. (md or ''))
        end)
        vim.lsp.enable('storm')
        vim.cmd.edit('spec/test_data/indent.bs')
        bs = vim.api.nvim_get_current_buf()
        vim.cmd.edit('README.md')
        md = vim.api.nvim_get_current_buf()
        assert.is_true(wait(function() return Buffer.storm_id(bs) ~= nil end))
        vim.wait(200)
        assert.is_nil(Buffer.storm_id(md))
    end)

    it(':lsp restart storm re-opens Storm buffers', function()
        vim.api.nvim_buf_set_text(bufnr, 0, 0, 0, 0, { ' ' })
        local old = Lsp.client()
        vim.cmd('lsp restart storm')
        assert.is_true(wait(function() return Lsp.is_running() and Lsp.client() ~= old end))

        assert_reopened()
        assert.is_true(wait_colors(), 'Storm colors the re-opened buffer')

        vim.api.nvim_buf_set_text(bufnr, 1, 0, 1, 0, { ' ' })
        assert.is_true(wait_colors(), 'edits work after the restart')
    end)

    it('after a crash, commands refuse until :lsp enable storm re-opens the buffers', function()
        local crashed = StormTest.record()
        crash()
        assert.is_true(wait(function() return Lsp.client() == nil end))
        assert.is_true(crashed.wait_for('Client storm quit with exit code'), "Neovim's warning")
        crashed.restore()

        vim.api.nvim_buf_set_text(bufnr, 0, 0, 0, 0, { ' ' })
        local out = StormTest.record()
        vim.cmd.Storm({ 'debug', 'tree' })
        out.restore()
        assert.is_true(out.find('not running for this buffer'))
        assert.is_false(Lsp.is_running(), 'an edit or a command does not start it')

        vim.cmd('lsp enable storm')
        assert.is_true(wait(function() return Lsp.client(bufnr) ~= nil end))
        -- With the edit, as part of the text
        assert_reopened()
        assert.is_true(wait_colors())
    end)

    it(':lsp stop storm stops Storm without a warning, showing its farewell', function()
        local out = StormTest.record()
        vim.cmd('lsp stop storm')
        assert.is_true(wait(function() return Lsp.client() == nil end))
        out.restore()
        assert.is_false(out.find('quit with exit code'), 'no warning')
    end)

    it("logs Storm's messages about starting and opening files (window/logMessage)", function()
        StormTest.stop()
        local logged = {}
        local log_message = vim.lsp.handlers['window/logMessage']
        vim.lsp.handlers['window/logMessage'] = function(_, params) table.insert(logged, params.message) end
        finally(function() vim.lsp.handlers['window/logMessage'] = log_message end)
        local out = StormTest.record()
        StormTest.start()
        local ok = wait(function()
            local text = table.concat(logged, '\n')
            return text:find('Language server started') and text:find('Opened small_source%.bs')
        end)
        out.restore()
        assert.is_true(ok, vim.inspect(logged))
        assert.is_false(out.find('Opened'), 'not shown')
    end)
end)
