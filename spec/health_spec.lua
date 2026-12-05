---@diagnostic disable: undefined-global, undefined-field, duplicate-set-field
-- :checkhealth storm-mode
local Health = require('storm-mode.health')

describe(':checkhealth storm-mode', function()
    it('reports the setup and Storm, without problems in the test setup', function()
        local out = {}
        local orig = {}
        for _, level in ipairs({ 'start', 'ok', 'info', 'warn', 'error' }) do
            orig[level] = vim.health[level]
            vim.health[level] = function(msg) table.insert(out, level .. ': ' .. msg) end
        end
        finally(function()
            for level, f in pairs(orig) do
                vim.health[level] = f
            end
        end)
        Health.check()
        local text = table.concat(out, '\n')
        assert.is_nil(text:find('warn:') or text:find('error:'), text)
        assert.matches('ok: compiler: ', text)
        assert.matches('ok: %.bs files are basicstorm', text)
        assert.matches('info: not running', text)
    end)
end)
