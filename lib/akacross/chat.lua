-- Small chat/log facade for standalone mods that do not load functions.lua.
local M = { _VERSION = '0.2.0' }

M.colors = {
    grey = 0xC8C8C8,
    green = 0x6BE86B,
    yellow = 0xE8E86B,
    red = 0xE86B6B,
    blue = 0x6BB6E8,
}

function M.helpers(scriptName, shortName, opts)
    opts = opts or {}
    local available = opts.available or function()
        return type(isSampAvailable) == 'function' and isSampAvailable()
    end
    local send = opts.send or sampAddChatMessage
    local label = tostring(shortName or scriptName or 'script'):upper()
    local display = tostring(scriptName or shortName or 'script')

    local function say(message, color)
        if not available() or type(send) ~= 'function' then return false end
        send(("{%06x}[%s]{FFFFFF} %s"):format(color or M.colors.grey, display, message), -1)
        return true
    end

    --[[
        `log` goes through the script's shared akacross.log logger (0.2.0),
        so it lands in logs\akacross.log, and at info - errors and warnings
        through the third return, `L.error(...)` / `L.warn(...)`. `log` stays
        a plain function because it is handed to modules that check for one.
        An explicit opts.log, or a missing akacross.log, keeps the old printer.
    ]]
    local L
    if opts.log == nil then
        local ok, logM = pcall(require, 'akacross.log')
        if ok and type(logM) == 'table' and logM.setup then L = logM.setup{name = scriptName} end
    end
    if not L then
        local output = opts.log or print
        local function printer(tag)
            return function(fmt, ...)
                local message = select('#', ...) > 0 and fmt:format(...) or tostring(fmt)
                output(("[%s] %s%s"):format(label, tag, message))
            end
        end
        L = {error = printer('error: '), warn = printer('warning: '), info = printer(''),
             debug = function() end, trace = function() end}
    end
    local function log(message)
        L.info('%s', tostring(message))
    end
    return say, log, L
end

return M
