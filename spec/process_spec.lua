---@diagnostic disable: undefined-global, undefined-field, need-check-nil, param-type-mismatch, missing-parameter, duplicate-set-field, missing-fields
-- The Storm process's output and exit, with a shell script in place of Storm
local Lsp = require('storm-mode.lsp')

local function wait(cond, ms) return vim.wait(ms or StormTest.TIMEOUT_MS, cond, 20) end

---Run a shell script as the compiler until it exits, recording what is shown
---@param lines string[] the script's body
---@return storm-mode.test.recording
local function run_stand_in(lines)
    if Lsp.is_running() then
        StormTest.stop()
        wait(function() return not Lsp.is_running() end)
    end
    local script = vim.fn.tempname()
    vim.fn.writefile(vim.list_extend({ '#!/bin/sh' }, lines), script)
    vim.fn.setfperm(script, 'rwx------')
    local compiler = Lsp.settings().compiler
    StormTest.settings({ compiler = script })
    local out = StormTest.record()
    vim.cmd.edit('spec/test_data/small_source.bs')
    local bufnr = vim.api.nvim_get_current_buf()
    local ok, err = pcall(function()
        vim.lsp.enable(Lsp.NAME)
        wait(function() return Lsp.is_running() end)
        wait(function() return not Lsp.is_running() end)
    end)
    vim.lsp.enable(Lsp.NAME, false)
    vim.api.nvim_buf_delete(bufnr, { force = true })
    out.restore()
    StormTest.settings({ compiler = compiler })
    vim.fn.delete(script)
    assert(ok, err)
    return out
end

describe('the Storm process', function()
    it('shows stderr a whole line at a time (window/showMessage)', function()
        local out = run_stand_in({
            'printf "Language server started.\\n"',
            -- One line in two pieces, saying neither "warning" nor "error"
            'printf "lockix.c:126: MPS ASSERTION " >&2',
            'sleep 0.2',
            'printf "FAILED: res == 0\\n" >&2',
            'printf "Opened main.bs in 248.74 ms\\n"',
        })
        local stderr = vim.tbl_filter(function(n) return n.msg:find('MPS', 1, true) end, out.notifications)
        assert.are.same(
            { { msg = 'LSP[storm] lockix.c:126: MPS ASSERTION FAILED: res == 0', level = vim.log.levels.WARN } },
            stderr
        )
    end)
end)
