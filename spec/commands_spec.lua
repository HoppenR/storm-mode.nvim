---@diagnostic disable: undefined-global, undefined-field, need-check-nil, param-type-mismatch, missing-parameter, duplicate-set-field, missing-fields
-- :Storm commands without Storm: they need a buffer attached to Storm, and
-- never start it themselves
local Lsp = require('storm-mode.lsp')

---Every command that needs Storm
local COMMANDS = {
    { 'doc', 'core.Str' },
    { 'eval', '1 + 2' },
    { 'run' },
    { 'run', 'cursor' },
    { 'reload' },
    { 'reload', 'package' },
    { 'reload', '%' },
    { 'repl' },
    { 'repl', 'reset' },
    { 'repl', 'list' },
    { 'debug', 'tree' },
    { 'debug', 'content' },
    { 'debug', 'error' },
}

describe(':Storm', function()
    local bufnr

    after_each(function() vim.api.nvim_buf_delete(bufnr, { force = true }) end)

    ---Run every command; the warnings they gave
    local function warnings()
        local out = StormTest.record()
        for _, command in ipairs(COMMANDS) do
            vim.cmd.Storm(command)
        end
        vim.cmd('1Storm eval') -- with a range
        out.restore()
        return vim.tbl_map(function(n) return n.msg end, out.notifications)
    end

    it('completes after an abbreviation of :Storm', function()
        bufnr = vim.api.nvim_create_buf(true, false)
        local Commands = require('storm-mode.commands')
        assert.are.same({ 'debug', 'doc', 'eval', 'reload', 'repl', 'run' }, Commands._complete_command('', 'Sto ', 4))
        assert.are.same({ 'list', 'reset' }, Commands._complete_command('', 'Stor repl ', 10))
        assert.are.same({}, Commands._complete_command('', 'Set ', 4))
    end)

    it('refuse in a buffer that is not a Storm buffer', function()
        bufnr = vim.api.nvim_create_buf(true, false)
        vim.api.nvim_set_current_buf(bufnr)
        local msgs = warnings()
        assert.are.equal(#COMMANDS + 1, #msgs)
        for _, msg in ipairs(msgs) do
            assert.are.equal('Storm: not a Storm buffer, see :help storm-mode.filetypes', msg)
        end
        assert.are.same({}, require('storm-mode.commands')._complete_command('core.St', 'Storm doc core.St', 0))
        assert.is_false(Lsp.is_running())
    end)

    it("refuse in a Storm buffer while Storm isn't running, and don't start it", function()
        vim.cmd.edit('spec/test_data/small_source.bs')
        bufnr = vim.api.nvim_get_current_buf()
        local msgs = warnings()
        assert.are.equal(#COMMANDS + 1, #msgs)
        for _, msg in ipairs(msgs) do
            assert.are.equal('Storm: ' .. Lsp.NOT_RUNNING, msg)
        end
        vim.wait(200)
        assert.is_false(Lsp.is_running())
    end)
end)
