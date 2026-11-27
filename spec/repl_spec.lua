---@diagnostic disable: undefined-global, undefined-field, need-check-nil, param-type-mismatch
-- The REPL buffer (:Storm repl) with Storm
local Lsp = require('storm-mode.lsp')
local Repl = require('storm-mode.repl')

local function wait(cond, ms) return vim.wait(ms or StormTest.TIMEOUT_MS, cond, 20) end

describe('REPL buffer', function()
    local src, out

    local function lines() return vim.api.nvim_buf_get_lines(Repl.buf(), 0, -1, false) end
    local function has_line(text)
        return wait(function() return vim.tbl_contains(lines(), text) end)
    end
    ---Type at the prompt and press <CR>
    local function submit(text)
        vim.api.nvim_set_current_buf(Repl.buf())
        vim.cmd('stopinsert')
        vim.api.nvim_feedkeys(vim.keycode('A' .. text .. '<CR><Esc>'), 'xt', false)
    end

    setup(function()
        require('storm-mode').setup({
            compiler = os.getenv('STORM_COMPILER'),
            root = os.getenv('STORM_ROOT'),
            include = { { path = 'spec/test_data/demo', package = 'demo' } },
        })
        vim.cmd.edit('spec/test_data/demo/main.bs')
        src = vim.api.nvim_get_current_buf()
        vim.cmd.Storm('start')
    end)

    teardown(function()
        vim.cmd.Storm('quit')
        wait(function() return not Lsp.is_running() end)
        if Repl.buf() then vim.api.nvim_buf_delete(Repl.buf(), { force = true }) end
        vim.api.nvim_buf_delete(src, { force = true })
        require('storm-mode').setup({ include = {} })
    end)

    before_each(function()
        vim.cmd('silent! only')
        vim.api.nvim_set_current_buf(src)
        vim.cmd.Storm('start') -- :Storm quit (below) turns storm-mode off
        vim.cmd.Storm('repl')
        Repl.reset() -- each test starts with a new REPL
        out = StormTest.record()
    end)

    after_each(function()
        out.restore()
        vim.cmd('stopinsert')
    end)

    it('opens a prompt buffer in a split', function()
        assert.are.equal('prompt', vim.bo[Repl.buf()].buftype)
        assert.are.equal(Repl.buf(), vim.api.nvim_get_current_buf())
        assert.are.equal(2, #vim.api.nvim_tabpage_list_wins(0))
    end)

    it('keeps variables between inputs, and shows output and errors', function()
        submit('Int x = 3')
        assert.is_true(has_line('=> x = 3'))
        submit('x + 1')
        assert.is_true(has_line('=> 4'))
        submit('greet()') -- the package of the buffer the REPL was opened from
        assert.is_true(has_line('Hello from Storm'))
        assert.is_true(has_line('=> <void>'))
        submit('nope')
        assert.is_true(wait(function() return lines()[#lines() - 1]:find('Can not find "nope"', 1, true) ~= nil end))
        assert.are.equal('bs> ', lines()[#lines()], 'the prompt stays last')
    end)

    it('completes Storm names, from the package of the buffer it was opened from', function()
        local words = vim.tbl_map(
            function(item) return item.word end,
            require('storm-mode.complete').items('gre', Repl.buf())
        )
        assert.are.same({ 'greet' }, words)
        assert.matches('storm%-mode%.complete', vim.bo[Repl.buf()].complete)
    end)

    it('recalls earlier inputs with <Up>', function()
        submit('1 + 1')
        assert.is_true(has_line('=> 2'))
        vim.api.nvim_feedkeys(vim.keycode('A<Up><Esc>'), 'xt', false)
        assert.are.equal('bs> 1 + 1', lines()[#lines()])
    end)

    it(':Storm eval adds to the REPL buffer, and echoes only when it is not shown', function()
        submit('Int y = 5')
        assert.is_true(has_line('=> y = 5'))
        vim.cmd('stopinsert')
        vim.api.nvim_set_current_win(vim.fn.win_findbuf(src)[1])
        vim.cmd.Storm({ 'eval', 'y * 2' })
        assert.is_true(has_line('bs> y * 2'))
        assert.is_true(has_line('=> 10'))
        assert.is_nil(out.text():find('=> 10', 1, true), 'not echoed while shown')

        vim.cmd('only') -- hide the REPL buffer
        vim.cmd.Storm({ 'eval', 'y * 3' })
        assert.is_true(out.wait_for('=> 15'))
        assert.is_true(has_line('=> 15'))
    end)

    it(':Storm repl reset starts over with a new REPL and clears the buffer', function()
        submit('Int z = 1')
        assert.is_true(has_line('=> z = 1'))
        vim.cmd.Storm({ 'repl', 'reset' })
        assert.are.same({ 'bs> ' }, lines())
        submit('z')
        assert.is_true(wait(function() return lines()[#lines() - 1]:find('Can not find "z"', 1, true) ~= nil end))
    end)

    it('is cleared when a new Storm process starts, after saying that Storm stopped', function()
        submit('2 + 2')
        assert.is_true(has_line('=> 4'))
        vim.cmd.Storm('quit')
        assert.is_true(has_line('-- Storm stopped; the REPL starts over with the next Storm --'))
        vim.api.nvim_set_current_buf(src)
        vim.cmd.Storm('start')
        assert.is_true(wait(function() return Lsp.is_running() and #lines() == 1 end))
        assert.are.same({ 'bs> ' }, lines())
    end)
end)
