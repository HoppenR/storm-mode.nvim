-- :Storm, its subcommands and their completion
local M = {}

---@class storm-mode.commands.item
---@field impl fun(args: string[], rest: string, opts?: vim.api.keyset.create_user_command.command_args) `rest`: the unsplit text after the subcommand
---@field complete? fun(subcmd_arg_lead: string, arg_lead: string): string[]
---@field buffer? boolean acts on the current buffer, which must be a Storm buffer

---@param words string[]
---@return fun(lead: string): string[]
local function complete_words(words)
    return function(lead)
        return vim.tbl_filter(function(w) return vim.startswith(w, lead) end, words)
    end
end

local function buffer() return require('storm-mode.buffer') end
local function interactive() return require('storm-mode.interactive') end

---@type table<string, storm-mode.commands.item>
local debug_subcommands = {
    content = { impl = function() buffer().debug_content() end },
    error = { impl = function() buffer().debug_error() end },
    tree = { impl = function(_, _, opts) buffer().debug_tree(opts and opts.smods) end },
}

---The text of a command's range: the selected text for the last visual
---selection (`:'<,'>`), whole lines otherwise
---@param opts vim.api.keyset.create_user_command.command_args
---@return string[]
local function range_text(opts)
    local first, last = vim.fn.getpos("'<"), vim.fn.getpos("'>")
    if first[2] == opts.line1 and last[2] == opts.line2 then
        return vim.fn.getregion(first, last, { type = vim.fn.visualmode() })
    end
    return vim.api.nvim_buf_get_lines(0, opts.line1 - 1, opts.line2, false)
end

---@type table<string, storm-mode.commands.item>
local subcommand_tbl = {
    repl = {
        buffer = true, -- in the REPL buffer: the buffer it was opened from
        impl = function(args, _, opts)
            if args[1] == nil then
                require('storm-mode.repl').open(opts and opts.smods)
            elseif args[1] == 'reset' and #args == 1 then
                require('storm-mode.repl').reset()
            elseif args[1] == 'list' and #args == 1 then
                interactive().list_repls()
            else
                vim.notify('Storm: usage: :Storm repl [reset|list]', vim.log.levels.ERROR)
            end
        end,
        complete = complete_words({ 'list', 'reset' }),
    },
    doc = {
        buffer = true,
        impl = function(_, rest, opts)
            local name = vim.trim(rest)
            if name == '' then name = require('storm-mode.complete').name_at_cursor() or '' end
            if name == '' then
                vim.notify('Storm: no name given and none under the cursor', vim.log.levels.ERROR)
                return
            end
            require('storm-mode.doc').show(name, nil, opts and opts.smods)
        end,
        complete = function(subcmd_arg_lead, arg_lead)
            return require('storm-mode.complete').complete_cmdline(arg_lead, subcmd_arg_lead)
        end,
    },
    eval = {
        buffer = true,
        impl = function(_, rest, opts)
            local expr = vim.trim(rest)
            if expr == '' and opts and opts.range > 0 then expr = table.concat(range_text(opts), '\n') end
            interactive().eval(expr)
        end,
    },
    run = {
        buffer = true,
        impl = function(args)
            if args[1] ~= nil and args[1] ~= 'cursor' then
                vim.notify('Storm: usage: :Storm run [cursor]', vim.log.levels.ERROR)
                return
            end
            interactive().run(args[1] == 'cursor')
        end,
        complete = complete_words({ 'cursor' }),
    },
    reload = {
        buffer = true,
        impl = function(args)
            if args[1] == nil then
                interactive().reload_buffer()
            elseif args[1] == 'package' and #args == 1 then
                interactive().reload_package()
            else
                interactive().reload_files(args)
            end
        end,
        complete = function(lead)
            local files = vim.fn.getcompletion(lead:match('%S*$'), 'file')
            if not lead:find('%s') then table.insert(files, 1, 'package') end
            return vim.tbl_filter(function(w) return vim.startswith(w, lead:match('%S*$')) end, files)
        end,
    },
    debug = {
        buffer = true,
        impl = function(args, _, opts)
            if args == nil or args[1] == nil then return end
            local subcommand_key = args[1]
            local subcommand = debug_subcommands[subcommand_key]
            if not subcommand then
                vim.notify('Storm: Unknown debug command: ' .. subcommand_key, vim.log.levels.ERROR)
                return
            end
            subcommand.impl({}, '', opts)
        end,
        complete = function(subcmd_arg_lead)
            return vim.tbl_filter(
                function(key) return key:find(subcmd_arg_lead, 1, true) ~= nil end,
                vim.tbl_keys(debug_subcommands)
            )
        end,
    },
}

---@param opts vim.api.keyset.create_user_command.command_args
function M._handle_command(opts)
    local subcommand_key = opts.fargs[1]
    local args = #opts.fargs > 1 and vim.list_slice(opts.fargs, 2, #opts.fargs) or {}
    local rest = opts.args:match('^%s*%S+%s+(.-)%s*$') or ''
    local subcommand = subcommand_tbl[subcommand_key]
    if not subcommand then
        vim.notify('Storm: Unknown command: ' .. opts.fargs[1], vim.log.levels.ERROR)
        return
    end
    if subcommand.buffer and not buffer().require_mode() then return end
    subcommand.impl(args, rest, opts)
end

---The text after `:Storm`, or an abbreviation such as `:Sto`, on the command line
---@param cmdline string
---@return string?
local function command_args(cmdline)
    local pos = 1
    while true do
        local s, e, word = cmdline:find('(%a+)', pos)
        if s == nil then return nil end
        if vim.startswith('Storm', word) and word:sub(1, 1) == 'S' then return cmdline:sub(e + 1):match('^%s+(.*)$') end
        pos = e + 1
    end
end

---@param arg_lead string
---@param cmdline string
---@param _ integer
---@return string[]
function M._complete_command(arg_lead, cmdline, _)
    local args = command_args(cmdline)
    if args == nil then return {} end
    local subcmd_key, subcmd_arg_lead = args:match('^(%S+)%s+(.*)$')
    if subcmd_key and subcmd_arg_lead and subcommand_tbl[subcmd_key] and subcommand_tbl[subcmd_key].complete then
        return subcommand_tbl[subcmd_key].complete(subcmd_arg_lead, arg_lead)
    end

    if args:match('^%w*$') then
        local keys = vim.tbl_filter(
            function(key) return key:find(arg_lead, 1, true) ~= nil end,
            vim.tbl_keys(subcommand_tbl)
        )
        table.sort(keys)
        return keys
    end
    return {}
end

vim.api.nvim_create_user_command('Storm', M._handle_command, {
    nargs = '+',
    range = true, -- :'<,'>Storm eval
    complete = M._complete_command,
})

return M
