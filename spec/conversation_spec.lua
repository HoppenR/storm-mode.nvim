---@diagnostic disable: undefined-global, undefined-field, need-check-nil, param-type-mismatch, missing-parameter, missing-fields
-- Matching Storm's replies to requests and its text to commands, without Storm
local Conversation = require('storm-mode.conversation')
local sym = require('storm-mode.protocol').sym

local SENTINEL_REPLY = { sym 'supported', 'bs', sym 't' }

describe('a conversation with Storm', function()
    local conversation, sent, other, busy

    before_each(function()
        sent, other, busy = {}, {}, {}
        conversation = Conversation.new(
            function(message) table.insert(sent, message) end,
            function(item) table.insert(other, item) end,
            function(b) table.insert(busy, b) end
        )
    end)

    ---Storm says these: strings are text, tables are messages
    local function storm_says(...)
        for _, item in ipairs({ ... }) do
            conversation:receive(item)
        end
    end

    it('collects the text of a command until the reply to the sentinel', function()
        local result
        conversation:capture({ sym 'error', 1 }, { on_done = function(text) result = text end })
        assert.are.same({ { sym 'error', 1 }, { sym 'supported', 'bs' } }, sent, 'the command, then the sentinel')
        storm_says('No ', 'errors.\n')
        assert.is_nil(result, 'not done before the sentinel reply')
        storm_says(SENTINEL_REPLY)
        assert.are.equal('No errors.\n', result)
    end)

    it('gives text to commands in order', function()
        local results = {}
        conversation:capture({ sym 'error', 1 }, { on_done = function(text) results.first = text end })
        conversation:capture({ sym 'debug', 1, sym 't' }, { on_done = function(text) results.second = text end })
        storm_says('first output\n', SENTINEL_REPLY, 'second output\n', SENTINEL_REPLY)
        assert.are.same({ first = 'first output\n', second = 'second output\n' }, results)
    end)

    it('hands on text as it arrives', function()
        local chunks = {}
        conversation:capture({ sym 'run', 1, 5 }, {
            reply = true,
            on_text = function(chunk) table.insert(chunks, chunk) end,
            on_done = function() end,
        })
        storm_says('a\n', 'b\n')
        assert.are.same({ 'a\n', 'b\n' }, chunks)
    end)

    it('ends at the reply for commands that have one', function()
        local text, reply
        conversation:capture({ sym 'repl-eval', 'bs', '1 + 2', vim.NIL }, {
            reply = true,
            on_done = function(t, r)
                text, reply = t, r
            end,
        })
        assert.are.equal(1, #sent, 'no sentinel')
        storm_says('printed by eval\n', { sym 'repl-eval', '3' })
        assert.are.equal('printed by eval\n', text)
        assert.are.same({ '3' }, reply)
    end)

    it('collects only the sentinel without a command (what Storm prints on its own)', function()
        local result
        conversation:capture(nil, { on_done = function(text) result = text end })
        assert.are.same({ { sym 'supported', 'bs' } }, sent)
        storm_says('Language server started.\n', SENTINEL_REPLY)
        assert.are.equal('Language server started.\n', result)
    end)

    it('shares the sentinel queue with other `supported` requests', function()
        local supported, captured
        conversation:request({ sym 'supported', 'bs' }, function(r) supported = r end)
        conversation:capture({ sym 'error', 1 }, { on_done = function(text) captured = text end })
        storm_says(SENTINEL_REPLY, 'No errors.\n', SENTINEL_REPLY)
        assert.are.same({ 'bs', sym 't' }, supported)
        assert.are.equal('No errors.\n', captured)
    end)

    it('matches replies to requests of the same kind in order', function()
        local got = {}
        conversation:request({ sym 'complete-name', 'a', '/' }, function(r) table.insert(got, { 'first', r }) end)
        conversation:request({ sym 'indent', 1, 0 }, function(r) table.insert(got, { 'indent', r }) end)
        conversation:request({ sym 'complete-name', 'b', '/' }, function(r) table.insert(got, { 'second', r }) end)
        storm_says(
            { sym 'complete-name', 'a1' },
            { sym 'indent', 1, sym 'level', 2 },
            { sym 'complete-name', 'b1', 'b2' }
        )
        assert.are.same({
            { 'first', { 'a1' } },
            { 'indent', { 1, sym 'level', 2 } },
            { 'second', { 'b1', 'b2' } },
        }, got)
    end)

    it('fails requests, and commands with the text so far, when Storm exits', function()
        local got, text, err
        conversation:request({ sym 'documentation', 'x', '/' }, function(r, e) got = { r, e } end)
        conversation:capture({ sym 'reload', 1 }, {
            on_done = function(t, _, e)
                text, err = t, e
            end,
        })
        storm_says('Reloading...\n')
        conversation:fail('Storm exited')
        assert.are.same({ nil, 'Storm exited' }, got)
        assert.are.same({ 'Reloading...\n', 'Storm exited' }, { text, err })
    end)

    it('fails the oldest request of a message Storm failed to handle, with its error', function()
        local got = {}
        conversation:request(
            { sym 'documentation', 'Bad(x)', '/' },
            function(r, e) table.insert(got, { 'bad', r, e }) end
        )
        conversation:request(
            { sym 'documentation', 'Good', '/' },
            function(r, e) table.insert(got, { 'good', r, e }) end
        )
        -- Storm sends no reply for the first, only this text
        storm_says(
            'While processing (documentation "Bad(x)" "/"):\n',
            '@<unknown location>: Syntax error: x can not be resolved to a type.\n',
            { sym 'documentation', 'good docs' }
        )
        assert.are.same({
            { 'bad', nil, '@<unknown location>: Syntax error: x can not be resolved to a type.' },
            { 'good', { 'good docs' } },
        }, got)
    end)

    it('finds the failure in text that comes in pieces, and leaves other requests waiting', function()
        local err, other_reply
        conversation:request({ sym 'documentation', 'Bad(x)', '/' }, function(_, e) err = e end)
        conversation:request({ sym 'complete-name', 'a', '/' }, function(r) other_reply = r end)
        storm_says('While proc', 'essing (documentation "Bad(x)" "/"):\n@<unknown', ' location>: no\n')
        assert.are.equal('@<unknown location>: no', err)
        assert.is_nil(other_reply, 'another kind of request still waits for its reply')
        storm_says({ sym 'complete-name', 'a1' })
        assert.are.same({ 'a1' }, other_reply)
    end)

    it('is busy while messages wait for their reply, also while a reply leads to the next', function()
        conversation:request({ sym 'complete-name', 'a', '/' }, function()
            conversation:request({ sym 'complete-name', 'b', '/' }, function() end)
        end)
        conversation:request({ sym 'complete-name', 'c', '/' }, function() end)
        assert.are.same({ true }, busy)
        storm_says({ sym 'complete-name', 'a1' }, { sym 'complete-name', 'c1' })
        assert.are.same({ true }, busy, 'the request the first reply sent still waits')
        storm_says({ sym 'complete-name', 'b1' })
        assert.are.same({ true, false }, busy)
    end)

    it('is no longer busy after a failed message, or when Storm exits', function()
        conversation:request({ sym 'documentation', 'Bad(x)', '/' }, function() end)
        storm_says('While processing (documentation "Bad(x)" "/"):\n', 'error\n')
        assert.are.same({ true, false }, busy)
        conversation:capture({ sym 'error', 1 }, { on_done = function() end })
        conversation:fail('Storm exited')
        assert.are.same({ true, false, true, false }, busy)
    end)

    it('passes on text that belongs to no command, and messages nobody waits for', function()
        local captured
        conversation:capture({ sym 'error', 1 }, { on_done = function(text) captured = text end })
        storm_says('No errors.\n', SENTINEL_REPLY, 'program output\n', { sym 'something-new', 1 })
        assert.are.equal('No errors.\n', captured)
        assert.are.same({ 'program output\n', { sym 'something-new', 1 } }, other)
    end)
end)
