---@diagnostic disable: undefined-global, undefined-field, need-check-nil, param-type-mismatch, missing-parameter, duplicate-set-field, missing-fields
-- Storm's colors as semantic tokens, against a real Storm: after any edits, a
-- buffer has the colors Storm gives the same text in a newly opened buffer
local Lsp = require('storm-mode.lsp')

local function wait(cond, ms) return vim.wait(ms or StormTest.TIMEOUT_MS, cond, 20) end

---The buffer's semantic tokens, as "line:col-end type", in order
---@param bufnr integer
---@return string
local function tokens(bufnr)
    local out, seen = {}, {}
    for row, line in ipairs(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)) do
        for col = 0, #line - 1 do
            for _, t in ipairs(vim.lsp.semantic_tokens.get_at_pos(bufnr, row - 1, col) or {}) do
                local key = string.format('%d:%d-%d %s', t.line, t.start_col, t.end_col, t.type)
                if not seen[key] then
                    seen[key] = true
                    table.insert(out, key)
                end
            end
        end
    end
    return table.concat(out, ', ')
end

describe('colors from Storm', function()
    local bufnr, file

    ---Storm's colors for `text`, in a new Storm buffer
    local function colors_of(text)
        local other = vim.fn.tempname() .. '.bs'
        vim.fn.writefile(vim.split(text, '\n', { plain = true }), other, 'b')
        vim.cmd.split(other)
        local b = vim.api.nvim_get_current_buf()
        StormTest.start()
        -- Storm colors a new buffer in two steps: wait for the second
        local last, stable_since = nil, vim.uv.now()
        wait(function()
            local now = tokens(b)
            if now ~= last then
                last, stable_since = now, vim.uv.now()
            end
            return now ~= '' and vim.uv.now() - stable_since > 1200
        end)
        vim.cmd('bwipeout!')
        vim.fn.delete(other)
        return last
    end

    ---The buffer's colors become those of its text, newly opened
    local function assert_colors(what)
        local expected = colors_of(StormTest.buffer_text(bufnr))
        vim.api.nvim_set_current_buf(bufnr)
        assert.is_true(
            wait(function() return tokens(bufnr) == expected end, 5000),
            what .. ': ' .. tokens(bufnr) .. '\nexpected: ' .. expected
        )
    end

    setup(function()
        file = vim.fn.tempname() .. '.bs'
        vim.fn.writefile(vim.fn.readfile('spec/test_data/small_source.bs'), file)
    end)

    teardown(function() vim.fn.delete(file) end)

    before_each(function()
        vim.cmd('silent! only')
        vim.cmd.edit(file)
        bufnr = vim.api.nvim_get_current_buf()
        vim.cmd('let &undolevels = &undolevels')
        StormTest.start()
        vim.bo[bufnr].indentexpr = ''
        assert.is_true(wait(function() return tokens(bufnr) ~= '' end), 'Storm colors the buffer')
    end)

    after_each(function()
        StormTest.stop()
        wait(function() return not Lsp.is_running() end)
        vim.api.nvim_buf_delete(bufnr, { force = true })
    end)

    it(
        'colors a buffer when it is opened, with standard token types',
        function()
            assert.are.equal(
                '0:0-3 type, 0:4-17 function, 0:18-21 type, 0:22-25 variable, 0:27-30 type, 0:31-34 variable, '
                    .. '1:4-10 keyword, 1:11-14 variable, 1:17-20 variable',
                tokens(bufnr)
            )
        end
    )

    it('typing a comment at the start, and undoing', function()
        vim.cmd('normal! ggO// a comment åäö 😀\027')
        vim.cmd('let &undolevels = &undolevels')
        assert_colors('typed')
        vim.cmd('normal! u')
        assert_colors('undone')
    end)

    it('adding to a comment, and undoing (Storm sends no colors for the deletion)', function()
        vim.cmd('normal! ggO// a\027')
        vim.cmd('let &undolevels = &undolevels')
        assert_colors('comment')
        vim.cmd('normal! A b\027')
        vim.cmd('let &undolevels = &undolevels')
        assert_colors('added to')
        vim.cmd('normal! u')
        assert_colors('undone')
    end)

    it('typing at the end of the buffer, undo and redo', function()
        vim.cmd('normal! GoInt x = 1;\027')
        vim.cmd('let &undolevels = &undolevels')
        assert_colors('typed')
        vim.cmd('normal! u')
        assert_colors('undone')
        vim.cmd('execute "normal! \\<C-r>"')
        assert_colors('redone')
    end)

    it('substitute across the buffer and undo', function()
        vim.cmd('%s/lhs/left/g')
        vim.cmd('let &undolevels = &undolevels')
        assert_colors('substituted')
        vim.cmd('normal! u')
        assert_colors('undone')
    end)

    it('deleting the whole buffer and undoing', function()
        vim.cmd('normal! ggdG')
        vim.cmd('let &undolevels = &undolevels')
        assert.is_true(wait(function() return tokens(bufnr) == '' end), 'no colors left')
        vim.cmd('normal! u')
        assert_colors('undone')
    end)

    it('colors a buffer whose colors come after the token request gave up waiting', function()
        StormTest.stop()
        assert.is_true(wait(function() return not Lsp.is_running() end))
        local Server = require('storm-mode.server')
        local wait_ms = Server.color_wait_ms
        Server.color_wait_ms = 0 -- e.g. a file that uses a package Storm loads first
        finally(function() Server.color_wait_ms = wait_ms end)
        StormTest.start()
        assert.is_true(wait(function() return tokens(bufnr) ~= '' end), 'Storm colors the buffer')
    end)
end)
