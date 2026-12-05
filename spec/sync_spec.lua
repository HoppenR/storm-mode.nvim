---@diagnostic disable: undefined-global, undefined-field, need-check-nil, param-type-mismatch, missing-parameter, duplicate-set-field, missing-fields
-- Storm's copy of a buffer follows every kind of edit
local Server = require('storm-mode.server')

describe('buffer sync', function()
    local bufnr, file
    ---The text Storm should have: the opened text with the edits sent applied
    local model

    local function apply(text, from, to, new)
        local b0 = vim.str_byteindex(text, 'utf-32', from, false)
        local b1 = vim.str_byteindex(text, 'utf-32', to, false)
        return text:sub(1, b0) .. new .. text:sub(b1 + 1)
    end

    setup(function()
        file = vim.fn.tempname() .. '.bs'
        vim.fn.writefile(vim.fn.readfile('spec/test_data/small_source.bs'), file)
    end)

    teardown(function() vim.fn.delete(file) end)

    before_each(function()
        Server.trace = function(msg)
            if msg[2] ~= bufnr then return end
            if tostring(msg[1]) == 'open' then
                model = msg[4]
            elseif tostring(msg[1]) == 'edit' then
                model = apply(model, msg[4], msg[5], msg[6])
            end
        end
        vim.cmd.edit(file)
        bufnr = vim.api.nvim_get_current_buf()
        vim.cmd('let &undolevels = &undolevels') -- don't undo the initial content
        StormTest.start()
        vim.bo[bufnr].indentexpr = '' -- the steps test syncing, not indenting
    end)

    after_each(function()
        Server.trace = nil
        StormTest.stop()
        vim.api.nvim_buf_delete(bufnr, { force = true })
    end)

    ---Storm's copy is the buffer's text (with `storm` false: only the edits sent)
    ---@param what string
    ---@param storm boolean?
    local function assert_in_sync(what, storm)
        local text = StormTest.buffer_text(bufnr)
        -- The server sends a round's changes in the next round
        vim.wait(1000, function() return model == text end, 5)
        assert.are.equal(text, model, what .. ': the edits sent to Storm')
        if storm ~= false then assert.are.equal(text, StormTest.storm_text(bufnr), what .. ": Storm's copy") end
    end

    ---Run normal-mode keys as one step and check
    ---@param quiet boolean? ignore editor errors (e.g. a motion past the buffer end)
    ---@param storm boolean? whether to check Storm's copy (default true)
    local function step(keys, quiet, storm)
        vim.cmd((quiet and 'silent! ' or '') .. 'execute "normal! ' .. keys .. '"')
        vim.cmd('let &undolevels = &undolevels')
        assert_in_sync(keys, storm)
    end

    it('starts in sync', function() assert_in_sync('open') end)

    it('o on the last line, undo and redo', function()
        step('Goabc def ghi\\<Esc>')
        step('u')
        step('\\<C-r>')
    end)

    it('deleting a line and the whole buffer, and undo', function()
        step('Gdd')
        step('u')
        step('ggdG')
        step('u')
    end)

    it('deleting almost everything one character at a time', function()
        step('gg' .. string.rep('x', 200))
        step('Gdd')
        step('ggdG')
    end)

    it('fast typing in one insert, then undo', function()
        step('ggA' .. string.rep('ab ', 30) .. '\\<CR>' .. string.rep('cd ', 30) .. '\\<Esc>')
        step('u')
    end)

    it('multi-line visual change, substitute and undo', function()
        step('ggVjcnew text\\<Esc>')
        step('u')
        vim.cmd('%s/Int/Integer/g')
        assert_in_sync(':s')
        step('u')
    end)

    it('multi-byte text: Storm counts characters', function()
        step('ggO// åäö 😀 ñ\\<Esc>')
        step('ggf😀a🎉x\\<Esc>')
        step('ggdd')
    end)

    it('random edits, undos and redos', function()
        math.randomseed(12345)
        local actions = {
            function() return 'i' .. ('xyz'):rep(math.random(1, 3)) .. '\\<Esc>' end,
            function() return 'o' .. 'new line' .. '\\<Esc>' end,
            function() return 'x' end,
            function() return 'dd' end,
            function() return 'J' end,
            function() return 'yyp' end,
            function() return 'u' end,
            function() return 'uu' end,
            function() return '\\<C-r>' end,
            function() return 'Vjd' end,
            function() return 'cwreplaced\\<Esc>' end,
        }
        for _ = 1, 200 do
            local row = math.random(1, vim.api.nvim_buf_line_count(bufnr))
            local motion = row .. 'G' .. math.random(0, 20) .. '|'
            -- Only the edits sent: Storm applies some edits wrongly (see tmp/issues)
            step(motion .. actions[math.random(#actions)]() .. '\\<Esc>', true, false)
        end
        -- Several commands in one event-loop round, sent together
        vim.cmd('normal! ggdd')
        vim.cmd('normal! Gyyp')
        vim.cmd('normal! u')
        vim.cmd('silent! %s/e/EE/g')
        assert_in_sync('several commands', false)
    end)

    it('leaving the filetype and coming back opens the buffer again', function()
        vim.bo[bufnr].filetype = 'stormtestnone'
        vim.api.nvim_buf_set_text(bufnr, 0, 0, 0, 0, { 'X' }) -- while not a Storm buffer
        vim.bo[bufnr].filetype = 'basicstorm'
        assert_in_sync('reopened')
    end)

    it(':e! keeps the buffer and Storm in sync', function()
        vim.api.nvim_buf_set_text(bufnr, 0, 0, 0, 0, { 'X' })
        vim.cmd('edit!')
        vim.wait(100)
        assert.are.equal('basicstorm', vim.bo[bufnr].filetype)
        assert_in_sync(':e!')
    end)
end)
