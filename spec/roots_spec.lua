---@diagnostic disable: undefined-global, undefined-field, need-check-nil, param-type-mismatch, missing-parameter
-- Project roots (a `.storm/` directory, or a git repository): each has a Storm
-- of its own, with the root as a package
local Lsp = require('storm-mode.lsp')

---A project directory named `name`, with a `.storm/` directory and `files`
---@param name string
---@param package? string its name, in `.storm/package`
---@param files? table<string, string[]>
---@return string dir
local function project(name, package, files)
    local dir = vim.fs.joinpath(vim.fn.tempname(), name)
    vim.fn.mkdir(vim.fs.joinpath(dir, '.storm'), 'p')
    if package then vim.fn.writefile({ package }, vim.fs.joinpath(dir, '.storm', 'package')) end
    for file, lines in pairs(files or {}) do
        vim.fn.writefile(lines, vim.fs.joinpath(dir, file))
    end
    return dir
end

describe('project roots', function()
    it('are marked by .storm/, and named by .storm/package or their directory', function()
        assert.are.equal('my_app', Lsp.package_name(project('my-app')))
        assert.are.equal('_1234', Lsp.package_name(project('1234')))
        assert.are.equal('my.pkg', Lsp.package_name(project('pkg', 'my.pkg')))
        local dir = project('marked', nil, { ['main.bs'] = {} })
        local bufnr = vim.fn.bufadd(vim.fs.joinpath(dir, 'main.bs'))
        finally(function() vim.api.nvim_buf_delete(bufnr, { force = true }) end)
        assert.are.equal(vim.fs.normalize(dir), Lsp.root(bufnr))
    end)

    it('are the nearest directory with .storm, or else the git repository', function()
        local default = dofile('lsp/storm.lua').root_markers
        assert.are.same({ '.storm', '.git' }, default, 'the default (the tests use .storm only)')
        vim.lsp.config('storm', { root_markers = default })
        finally(function() vim.lsp.config('storm', { root_markers = { '.storm' } }) end)
        local repo = vim.fs.joinpath(vim.fn.tempname(), 'my-repo')
        vim.fn.mkdir(vim.fs.joinpath(repo, '.git'), 'p')
        local sub = project('sub')
        vim.fn.mkdir(vim.fs.joinpath(repo, 'lib'), 'p')
        vim.fn.rename(sub, vim.fs.joinpath(repo, 'lib', 'sub'))
        local function root_of(file)
            local bufnr = vim.fn.bufadd(vim.fs.joinpath(repo, file))
            local root = Lsp.root(bufnr)
            vim.api.nvim_buf_delete(bufnr, { force = true })
            return root
        end
        assert.are.equal(vim.fs.normalize(repo), root_of('lib/main.bs'))
        assert.are.equal(vim.fs.normalize(vim.fs.joinpath(repo, 'lib', 'sub')), root_of('lib/sub/x.bs'))
        assert.are.equal('my_repo', Lsp.package_name(repo))
    end)

    it('are a package for Storm, unless Storm knows them already', function()
        local dir = project('proj')
        local args = table.concat(Lsp.compiler_args(Lsp.settings(), dir), ' ')
        assert.matches('%-I proj ' .. vim.pesc(vim.fn.fnamemodify(dir, ':p')), args)
        assert.is_nil(table.concat(Lsp.compiler_args(Lsp.settings(), nil), ' '):find('proj', 1, true), 'no root')
        local inside_root = vim.fs.joinpath(Lsp.settings().root, 'core')
        assert.are.same(
            Lsp.compiler_args(Lsp.settings(), nil),
            Lsp.compiler_args(Lsp.settings(), inside_root),
            "in Storm's root"
        )
        StormTest.settings({ include = { { path = vim.fs.dirname(dir), package = 'mine' } } })
        finally(function() StormTest.settings({ include = {} }) end)
        assert.are.same(
            Lsp.compiler_args(Lsp.settings(), nil),
            Lsp.compiler_args(Lsp.settings(), dir),
            'in an include path'
        )
    end)

    describe('with Storm', function()
        local dir, main, lone

        before_each(function()
            dir = project('my-proj', nil, { ['main.bs'] = { 'Int answer() {', '    42;', '}' } })
            vim.cmd.edit(vim.fs.joinpath(dir, 'main.bs'))
            main = vim.api.nvim_get_current_buf()
            vim.cmd.edit('spec/test_data/small_source.bs')
            lone = vim.api.nvim_get_current_buf()
        end)

        after_each(function()
            StormTest.stop()
            vim.api.nvim_buf_delete(main, { force = true })
            vim.api.nvim_buf_delete(lone, { force = true })
        end)

        it('a project and files without one each get a Storm', function()
            StormTest.start()
            local project_client, lone_client = Lsp.client(main), Lsp.client(lone)
            assert.are_not.equal(project_client.id, lone_client.id)
            assert.are.equal(vim.fs.normalize(dir), project_client.root_dir)
            assert.is_nil(lone_client.root_dir)
            assert.is_true(vim.lsp.buf_is_attached(main, project_client.id))
            assert.is_true(vim.lsp.buf_is_attached(lone, lone_client.id))
            assert.is_false(vim.lsp.buf_is_attached(lone, project_client.id))
            -- The project is the package my_proj in its Storm
            local params = { name = 'my_proj.answer', scope = { context = dir, prefixes = {} } }
            assert.are.equal('answer', Lsp.request_sync(main, 'storm/docs', params, 5000)[1][1])
        end)
    end)
end)

describe('a package Storm cannot parse', function()
    local function wait(cond) return vim.wait(StormTest.TIMEOUT_MS, cond, 20) end
    local function colored(bufnr) return #(vim.lsp.semantic_tokens.get_at_pos(bufnr, 0, 1) or {}) > 0 end
    ---The messages of the diagnostics of the file `name`
    local function diagnostics(name)
        local out = {}
        for _, d in ipairs(vim.diagnostic.get()) do
            if vim.fs.basename(vim.api.nvim_buf_get_name(d.bufnr)) == name then table.insert(out, d.message) end
        end
        return out
    end
    local bufnr, out

    after_each(function()
        out.restore()
        StormTest.stop()
        vim.cmd('silent! %bwipeout!')
    end)

    it('says why Storm cannot open a file, and opens it after a reload that fixes it', function()
        local dir = project('broken', nil, {
            ['main.bs'] = { 'Int answer() {', '    42;', '}' },
            ['bad.bs'] = { 'void broken( {', '}' },
        })
        out = StormTest.record()
        vim.cmd.edit(vim.fs.joinpath(dir, 'main.bs'))
        bufnr = vim.api.nvim_get_current_buf()
        StormTest.start()
        assert.is_true(out.wait_for("Storm couldn't open main%.bs: bad%.bs:1: Syntax error"), out.text())
        assert.is_true(wait(function() return #diagnostics('bad.bs') == 1 end), 'a diagnostic where the error is')
        assert.is_false(colored(bufnr))
        vim.fn.writefile({ 'void broken() {', '}' }, vim.fs.joinpath(dir, 'bad.bs'))
        vim.cmd('Storm reload package')
        assert.is_true(wait(function() return colored(bufnr) end), 'Storm has the file now')
        assert.are.equal(StormTest.buffer_text(bufnr), StormTest.storm_text(bufnr))
        assert.are.same({}, diagnostics('bad.bs'))
    end)

    it('shows the syntax errors a changed grammar gives an open file, after a reload', function()
        local function grammar(token)
            return { 'use lang.bs;', 'optional delimiter = SDelimiter;', 'SExpr : SExpr(block), "' .. token .. '";' }
        end
        local dir = project('grammar', nil, {
            ['syntax.bnf'] = grammar('%%'),
            ['main.bs'] = { 'Int answer() {', '    1 %%;', '}' },
        })
        out = StormTest.record()
        vim.cmd.edit(vim.fs.joinpath(dir, 'main.bs'))
        bufnr = vim.api.nvim_get_current_buf()
        StormTest.start()
        assert.is_true(wait(function() return colored(bufnr) end))
        assert.are.same({}, diagnostics('main.bs'))
        vim.fn.writefile(grammar('$$'), vim.fs.joinpath(dir, 'syntax.bnf'))
        vim.cmd('Storm reload package')
        assert.is_true(wait(function() return #diagnostics('main.bs') == 1 end), 'without an edit')
    end)
end)
