---@diagnostic disable: undefined-global, undefined-field, need-check-nil, param-type-mismatch, missing-parameter, duplicate-set-field, missing-fields
-- Requests to the Storm of a buffer
local Lsp = require('storm-mode.lsp')

local function wait(cond, ms) return vim.wait(ms or StormTest.TIMEOUT_MS, cond, 20) end

describe('the client', function()
    local bufnr

    setup(function()
        vim.cmd.edit('spec/test_data/small_source.bs')
        bufnr = vim.api.nvim_get_current_buf()
        StormTest.start()
        -- The first syntax check: its output would go to code running meanwhile
        -- (see :help storm-mode.limitations)
        vim.wait(1000)
    end)

    teardown(function()
        StormTest.stop()
        wait(function() return not Lsp.is_running() end)
        vim.api.nvim_buf_delete(bufnr, { force = true })
    end)

    it("sends requests to the buffer's Storm, and refuses without one", function()
        local params = { textDocument = { uri = vim.uri_from_bufnr(bufnr) }, kind = 'content' }
        assert.matches('addTwoNumbers', Lsp.request_sync(bufnr, 'storm/debug', params, 5000).text)
        local scratch = vim.api.nvim_create_buf(false, true)
        finally(function() vim.api.nvim_buf_delete(scratch, { force = true }) end)
        assert.are.same({ nil, Lsp.NOT_RUNNING }, { Lsp.request_sync(scratch, 'storm/repls', {}, 1000) })
    end)

    it('streams the output of a request as it arrives', function()
        local chunks, result = {}, nil
        Lsp.request(
            bufnr,
            'storm/eval',
            { expr = 'print("streamed")' },
            function(r) result = r end,
            function(chunk) table.insert(chunks, chunk) end
        )
        assert.is_true(wait(function() return result ~= nil end))
        assert.are.equal('streamed\n', table.concat(chunks))
        assert.are.equal('streamed\n', result.text)
    end)
end)
