---@diagnostic disable: undefined-global, undefined-field, need-check-nil, param-type-mismatch, missing-parameter, duplicate-set-field, missing-fields
-- Storm's message format (dotted pairs decode to arrays with a `tail` field)
local Protocol = require('storm-mode.protocol')
local sym = Protocol.sym

---Bytes from hex pairs separated by spaces
local function bytes(hex)
    return (hex:gsub('(%x%x) ?', function(h) return string.char(tonumber(h, 16)) end))
end

-- (a 10 a "b"), declaring the symbol a
local simple = { sym 'a', 10, sym 'a', 'b' } ---@type storm-mode.sexp.list
local simple_bytes =
    bytes('00 00 00 00 1F 01 04 00 00 00 01 00 00 00 01 61 01 02 00 00 00 0A 01 05 00 00 00 01 01 03 00 00 00 01 62 00')

describe('messages', function()
    local codec
    before_each(function() codec = Protocol.new() end)

    it('are encoded as Storm does, and decoded', function()
        assert.are.equal(simple_bytes, codec:encode(simple))
        assert.are.same({ simple, '' }, { Protocol.new():decode(simple_bytes) })
        -- Numbers past a byte, nil, nested lists and dotted pairs (a documentation reply)
        local message = {
            sym 'documentation',
            {
                {
                    'print',
                    { { 's', 'core.Str', 'core.Str', vim.NIL } },
                    { 'core.lang.Public', tail = 'public' },
                    { 'Io.h', 256, 0x19203828 },
                },
            },
        }
        assert.are.same(message, (codec:decode(codec:encode(message))))
    end)

    it('are told apart from text, also when split across reads', function()
        assert.are.same({ 'Hello', simple_bytes }, { codec:decode('Hello' .. simple_bytes) })
        assert.are.same({ simple, ' world' }, { Protocol.new():decode(simple_bytes .. ' world') })
        local codec2, buffer, results = Protocol.new(), '', {}
        for i = 1, #simple_bytes do
            local decoded
            decoded, buffer = codec2:decode(buffer .. simple_bytes:sub(i, i))
            if decoded then table.insert(results, decoded) end
        end
        assert.are.same({ simple }, results)
    end)

    it('that are corrupt are skipped, with an error', function()
        -- A valid length, an invalid tag (0x09)
        local decoded, rest, err = codec:decode(bytes('00 00 00 00 03 01 09 00') .. simple_bytes)
        assert.are.same({ nil, simple_bytes }, { decoded, rest })
        assert.is_string(err)
        _, _, err = Protocol.new():decode(bytes('00 00 00 00 07 01 05 00 00 00 63 00'))
        assert.matches('unknown symbol', err)
    end)

    it("use Storm's symbol ids, per connection", function()
        -- Storm declares (color) with id 0x42
        codec:decode(bytes('00 00 00 00 10 01 04 00 00 00 42 00 00 00 05 63 6F 6C 6F 72 00'))
        assert.are.equal(bytes('00 00 00 00 07 01 05 00 00 00 42 00'), codec:encode({ sym 'color' }))
        local other = Protocol.new()
        local _, _, err = other:decode(codec:encode({ sym 'color' }))
        assert.matches('unknown symbol id 66', err)
    end)
end)
