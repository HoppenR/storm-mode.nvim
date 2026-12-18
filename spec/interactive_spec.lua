-- Eval, run and reload against Storm, with spec/test_data/demo as package `demo`
local Interactive = require('storm-mode.interactive')
local Lsp = require('storm-mode.lsp')

local MAIN = vim.fn.fnamemodify('spec/test_data/demo/main.bs', ':p')
local ANSWER_LINE = 6 -- `    40 + 2;`

local function wait(cond, ms) return vim.wait(ms or StormTest.TIMEOUT_MS, cond, 20) end

---All echoed lines (an echo can hold several lines of streamed output)
local function echoed_lines(out)
    local lines = {}
    for _, echo in ipairs(out.echoes) do
        vim.list_extend(lines, vim.split(echo.text, '\n', { plain = true }))
    end
    return lines
end

---Whether `expected` lines were echoed in this order (others may come between)
local function echoed_in_order(out, expected)
    local i = 1
    for _, line in ipairs(echoed_lines(out)) do
        if line == expected[i] then i = i + 1 end
    end
    return i > #expected
end

describe('interactive compilation', function()
    local bufnr, out

    ---Compile errors: what the server published (pushed)
    local function compile_diagnostics()
        local ns = vim.lsp.diagnostic.get_namespace(Lsp.client(bufnr).id, false)
        return vim.diagnostic.get(bufnr, { namespace = ns })
    end
    local function set_answer(text) vim.api.nvim_buf_set_lines(bufnr, ANSWER_LINE - 1, ANSWER_LINE, false, { text }) end

    setup(function()
        StormTest.settings({ include = { { path = 'spec/test_data/demo', package = 'demo' } } })
        vim.cmd.edit(MAIN)
        bufnr = vim.api.nvim_get_current_buf()
        StormTest.start()
    end)

    teardown(function()
        StormTest.stop()
        wait(function() return not Lsp.is_running() end)
        vim.api.nvim_buf_delete(bufnr, { force = true })
        StormTest.settings({ include = {} })
    end)

    before_each(function()
        vim.cmd('silent! only')
        vim.api.nvim_set_current_buf(bufnr)
        vim.fn.setqflist({}, 'f') -- the quickfix list is global: start without one
        out = StormTest.record()
    end)

    after_each(function()
        out.restore()
        -- Restore the demo package
        if vim.api.nvim_buf_get_lines(bufnr, ANSWER_LINE - 1, ANSWER_LINE, false)[1] ~= '    40 + 2;' then
            set_answer('    40 + 2;')
            -- Wait until it's done, so its output doesn't end up in the next test
            local rec = StormTest.record()
            vim.cmd.Storm({ 'reload' })
            rec.wait_for('Reloaded')
            rec.restore()
        end
    end)

    it('passes include paths to Storm', function()
        local args = table.concat(Lsp.compiler_args(Lsp.settings()), ' ')
        assert.matches('%-I demo .*spec/test_data/demo/', args)
    end)

    it(':Storm repl list shows the REPLs of the running Storm', function()
        assert.are.same('bs', Interactive.repls()[1])
        vim.cmd.Storm({ 'repl', 'list' })
        assert.is_true(out.wait_for("Storm: REPLs: 'bs'"))
    end)

    it(':Storm eval shows the result', function()
        vim.cmd.Storm({ 'eval', '1 + 2' })
        assert.is_true(out.wait_for('=> 3'))
        assert.is_true(echoed_in_order(out, { '=> 3' }))
    end)

    it(':Storm eval shows output printed by the expression before the result', function()
        vim.cmd.Storm({ 'eval', '{ print("from eval"); 2 + 2; }' })
        assert.is_true(out.wait_for('=> 4'))
        assert.is_true(echoed_in_order(out, { 'from eval', '=> 4' }), out.text())
    end)

    it('reports code running, and Storm busy for a while, as LSP progress', function()
        local Server = require('storm-mode.server')
        local events = {}
        local id = vim.api.nvim_create_autocmd('LspProgress', {
            callback = function(ev)
                local v = ev.data.params.value
                table.insert(events, v.kind .. (v.message and (' ' .. v.message) or ''))
            end,
        })
        local busy_ms = Server.busy_ms
        finally(function()
            vim.api.nvim_del_autocmd(id)
            Server.busy_ms = busy_ms
        end)
        Server.busy_ms = 0 -- anything Storm doesn't answer at once
        vim.cmd.Storm({ 'eval', '1 + 2' })
        assert.is_true(out.wait_for('=> 3'))
        assert.is_true(wait(function() return #events == 2 end))
        vim.wait(100)
        assert.are.same({ 'begin evaluating 1 + 2', 'end' }, events, 'only the exact report')
        events = {}
        assert.are.equal(StormTest.buffer_text(bufnr), StormTest.storm_text(bufnr))
        assert.is_true(wait(function() return #events == 2 end))
        assert.are.same({ 'begin working', 'end' }, events)
    end)

    it(':Storm eval resolves names in the package of the file', function()
        vim.cmd.Storm({ 'eval', 'answer()' })
        assert.is_true(out.wait_for('=> 42'))
    end)

    it(':Storm eval reports errors', function()
        vim.cmd.Storm({ 'eval', 'nope(' })
        local function errors()
            return vim.tbl_filter(function(n) return n.msg:find('syntax error') end, out.notifications)
        end
        assert.is_true(wait(function() return #errors() > 0 end))
        local found = errors()
        assert.are.equal(1, #found)
        assert.are.equal(vim.log.levels.ERROR, found[1].level)
    end)

    it(":'<,'>Storm eval evaluates the selection, or whole lines for other ranges", function()
        vim.api.nvim_win_set_cursor(0, { ANSWER_LINE, 4 }) -- "40 + 2;"
        vim.api.nvim_feedkeys(vim.keycode('v5l:Storm eval<CR>'), 'x', false)
        assert.is_true(out.wait_for('=> 42'))
        vim.cmd(ANSWER_LINE .. 'Storm eval') -- "    40 + 2;"
        assert.is_true(wait(function()
            return #vim.tbl_filter(function(e) return e.text == '=> 42' end, out.echoes) == 2
        end))
    end)

    it('offers :Storm commands as code actions, which run them', function()
        local client = assert(Lsp.client(bufnr))
        local function titles(from, to)
            local params = {
                textDocument = { uri = vim.uri_from_bufnr(bufnr) },
                range = { start = from, ['end'] = to or from },
                context = { diagnostics = {} },
            }
            local actions = assert(client:request_sync('textDocument/codeAction', params, 5000, bufnr)).result
            return vim.tbl_map(function(a) return a.title end, actions)
        end
        local at = { line = ANSWER_LINE - 1, character = 4 }
        local run_and_reload = { 'Run the function at the cursor', "Run the file's functions", 'Reload the file' }
        assert.are.same(run_and_reload, titles(at))
        local selected = titles(at, { line = ANSWER_LINE - 1, character = 10 })
        assert.are.same({ 'Evaluate the selection', unpack(run_and_reload) }, selected)

        -- As the default gra does, with a filter and apply
        local function apply(title)
            vim.lsp.buf.code_action({ apply = true, filter = function(a) return a.title == title end })
        end
        vim.api.nvim_win_set_cursor(0, { 2, 4 }) -- in greet()
        apply('Run the function at the cursor')
        assert.is_true(out.wait_for('=> <void>'), out.text())
        vim.api.nvim_win_set_cursor(0, { ANSWER_LINE, 4 })
        vim.api.nvim_feedkeys(vim.keycode('v5l<Esc>'), 'x', false) -- "40 + 2"
        vim.lsp.buf.code_action({
            apply = true,
            range = { start = { ANSWER_LINE, 4 }, ['end'] = { ANSWER_LINE, 9 } },
            filter = function(a) return a.title == 'Evaluate the selection' end,
        })
        assert.is_true(out.wait_for('=> 42'), out.text())
    end)

    it(':Storm run shows the results and output of all functions as they arrive', function()
        vim.cmd.Storm({ 'run' })
        -- On failure, show what did arrive
        assert.is_true(out.wait_for('demo%.greet: <void>'), out.text())
        assert.is_true(out.wait_for('demo%.answer: 42'), out.text())
        local lines = echoed_lines(out)
        assert.is_true(vim.tbl_contains(lines, 'demo.answer: 42'), out.text())
        assert.is_true(vim.tbl_contains(lines, 'Hello from Storm'))
        assert.is_true(#out.echoes < #lines, 'lines arriving together are echoed together')
    end)

    it(':Storm run cursor runs the function at the cursor and shows its result', function()
        vim.api.nvim_win_set_cursor(0, { 2, 4 }) -- in greet()
        vim.cmd.Storm({ 'run', 'cursor' })
        assert.is_true(out.wait_for('=> <void>'))
        assert.is_true(echoed_in_order(out, { 'Hello from Storm', '=> <void>' }), out.text())
    end)

    it('type errors found by :Storm run become diagnostics, cleared after fixing', function()
        set_answer('    "not an int";')
        vim.cmd.Storm({ 'reload' })
        assert.is_true(out.wait_for('Reloaded 1 files'))
        vim.cmd.Storm({ 'run' })
        assert.is_true(wait(function() return #compile_diagnostics() > 0 end))
        local diagnostic = compile_diagnostics()[1]
        assert.are.equal(ANSWER_LINE - 1, diagnostic.lnum)
        assert.matches('Type error: Expected core%.Int but got core%.Str', diagnostic.message)

        set_answer('    40 + 2;')
        vim.cmd.Storm({ 'reload' })
        assert.is_true(wait(function() return #compile_diagnostics() == 0 end))
    end)

    it(':Storm reload and :Storm reload package report what was reloaded', function()
        vim.cmd.Storm({ 'reload' })
        assert.is_true(out.wait_for('Storm: Reloaded 1 files'))
        vim.cmd.Storm({ 'reload', 'package' })
        assert.is_true(out.wait_for('Storm: Reloaded 0 files and 1 packages'))
        for _, n in ipairs(out.notifications) do
            if n.msg:find('Reloaded') then assert.are.equal(vim.log.levels.INFO, n.level) end
        end
    end)

    it(':Storm reload {file} reloads the given files', function()
        vim.cmd.Storm({ 'reload', '%' })
        assert.is_true(out.wait_for('Storm: Reloaded 1 files'))
        local completions = require('storm-mode.commands')._complete_command('', 'Storm reload ', 0)
        assert.are.equal('package', completions[1])
        assert.is_true(#completions > 1, 'file names are completed too')
    end)

    it('reloaded buffer content is used by run', function()
        set_answer('    40 + 3;')
        vim.cmd.Storm({ 'reload' })
        assert.is_true(out.wait_for('Reloaded'))
        vim.cmd.Storm({ 'run' })
        assert.is_true(out.wait_for('demo%.answer: 43'))
    end)
end)
