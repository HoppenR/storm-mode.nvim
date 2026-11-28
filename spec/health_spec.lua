---@diagnostic disable: undefined-global, undefined-field, duplicate-set-field
-- :checkhealth storm-mode
local Health = require('storm-mode.health')

---Messages reported with vim.health.{ok,info} while running fn
---@param fn function
---@return { level: string, msg: string }[]
local function reports(fn)
    local out = {}
    local orig = { ok = vim.health.ok, info = vim.health.info }
    for level in pairs(orig) do
        vim.health[level] = function(msg) table.insert(out, { level = level, msg = msg }) end
    end
    finally(function()
        for level, f in pairs(orig) do
            vim.health[level] = f
        end
    end)
    fn()
    return out
end

describe('health: autocomplete', function()
    local bufnr
    before_each(function()
        vim.go.autocomplete = false
        bufnr = vim.api.nvim_create_buf(false, true)
    end)
    after_each(function()
        vim.go.autocomplete = false
        vim.api.nvim_buf_delete(bufnr, { force = true })
    end)

    it('suggests it when off', function()
        local out = reports(Health._check_autocomplete)
        assert.are.equal(1, #out)
        assert.are.equal('info', out[1].level)
        assert.matches("'autocomplete' is off", out[1].msg)
    end)

    it('is ok when on globally', function()
        vim.go.autocomplete = true
        local out = reports(Health._check_autocomplete)
        assert.are.equal('ok', out[1].level)
        assert.matches("'autocomplete' is on: ", out[1].msg)
    end)

    it('is ok when on in a storm-mode buffer', function()
        vim.bo[bufnr].filetype = 'storm'
        vim.bo[bufnr].autocomplete = true
        local out = reports(Health._check_autocomplete)
        assert.are.equal('ok', out[1].level)
        assert.matches('in storm%-mode buffers', out[1].msg)
    end)

    it('ignores other buffers', function()
        vim.bo[bufnr].autocomplete = true
        local out = reports(Health._check_autocomplete)
        assert.are.equal('info', out[1].level)
    end)
end)
