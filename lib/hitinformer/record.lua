--[[
    hitinformer.record - what is kept of a hit after it has happened.

      the feeds      the last few dealt and taken hits, for the two overlays
      the damage log this session's lines for the Log tab, and a file per day
                     in logs\hitinformer\YYYY-MM-DD.log

    NAMES AND IDS: THE FEED MAY, THE LOG NEVER DOES

    1.0.3 wrote "Outgoing damage to Name_Surname[118]" into every log line and
    a file named after the server's IP, and could also log every hit between
    two OTHER players - a lasting record of who was where and who fought whom.
    The damage log here keeps only the hit itself: how much, with what, where
    on the body, and for hits you dealt how far. logLine() has no way to take
    a name or an id, on any server.

    The feed is on screen for a few seconds and says who you hit and who hit
    you, the way a deathmatch player expects - but only when the caller says
    so (feedLine's `showWho`). The entry decides that from the player's toggle
    and hitinformer.servers: on a listed roleplay server a feed line carries no
    name, no id and no attacker distance.

    WRITES ARE BATCHED. A burst of fire is dozens of lines a second; they are
    buffered and appended with one open/close per flush() (the entry flushes on
    a timer and on shutdown) instead of one per line.

    Colour tags in feed lines are {RRGGBB}, drawn by imgui_funcs.TextColoredRGB.
    Every line also carries its plain text, which is what gets measured, logged
    and copied.
]]

local M = { _VERSION = '0.2.0' }

local DEALT_RGB = 0x6BE86B   -- akacross.chat's green
local TAKEN_RGB = 0xE86B6B   -- and its red
local DIM_RGB   = 0xB4B4B4

M.MAX_LOG_LINES = 500
M.MAX_FEED = 8

-- ---------------------------------------------------------------------------
-- Setup
-- ---------------------------------------------------------------------------
local env = {
    now = function() return os.clock() * 1000 end,
    dir = nil,
    date = os.date,
}

--- setup{dir =, now =, date =}. `dir` is the log directory with a trailing
--- separator; nil keeps the log in memory only.
function M.setup(opts)
    opts = opts or {}
    if opts.now then env.now = opts.now end
    if opts.date then env.date = opts.date end
    env.dir = opts.dir
    return M
end

-- ---------------------------------------------------------------------------
-- Formatting
-- ---------------------------------------------------------------------------
--- 46.2 -> "46.2", 46.0 -> "46". Damage in SA-MP is mostly fractional, and a
--- trailing ".0" on the whole ones is noise.
function M.damageText(d)
    d = d or 0
    local r = math.floor(d * 10 + 0.5) / 10
    if r == math.floor(r) then return ('%d'):format(r) end
    return ('%.1f'):format(r)
end

local function distanceText(m)
    if not m then return nil end
    return ('%dm'):format(math.floor(m + 0.5))
end

local function whoText(rec)
    if rec.playerId == nil then return nil end
    return ('%s[%d]'):format(rec.name or '?', rec.playerId)
end

--[[
    feedLine(rec, showWho) -> the coloured line and its plain twin.

      dealt   46.2  Name_Surname[118]  Desert Eagle  head  23m
      taken   -9.9  Name_Surname[118]  M4  torso  40m

    Without showWho the name and id are left out, and a taken line also drops
    the distance - how far away the shooter stood is information about them.
    The distance on a dealt line is to the player you shot at, which you can
    see.
]]
function M.feedLine(rec, showWho)
    local dmg = M.damageText(rec.damage)
    local who = showWho and whoText(rec) or nil
    local whoPart = who and (who .. '  ') or ''
    local dist
    if rec.kind == 'dealt' or showWho then dist = distanceText(rec.distance) end
    local distPart = dist and ('  ' .. dist) or ''
    local sign, rgb = '', DEALT_RGB
    if rec.kind ~= 'dealt' then sign, rgb = '-', TAKEN_RGB end
    local colored = ('{%06X}%s%s{FFFFFF}  %s%s  {%06X}%s%s'):format(
        rgb, sign, dmg, whoPart, rec.weaponName, DIM_RGB, rec.bodyName, distPart)
    local plain = ('%s%s  %s%s  %s%s'):format(sign, dmg, whoPart, rec.weaponName, rec.bodyName, distPart)
    return colored, plain
end

--- The log line for a record, without the timestamp. Never a name or an id.
function M.logLine(rec)
    local dmg = M.damageText(rec.damage)
    if rec.kind == 'dealt' then
        local dist = distanceText(rec.distance)
        return ('GIVE %s - %s - %s%s'):format(dmg, rec.weaponName, rec.bodyName, dist and (' - ' .. dist) or '')
    end
    return ('TAKE %s - %s - %s'):format(dmg, rec.weaponName, rec.bodyName)
end

-- ---------------------------------------------------------------------------
-- Feeds
-- ---------------------------------------------------------------------------
local feeds = {dealt = {}, taken = {}}
local versions = {dealt = 0, taken = 0}

--[[
    push into a feed. `limit` is how many lines that overlay shows; anything
    older is dropped here rather than hidden, so a feed never grows past it.
    Newest first, because that is the order the overlay reads in. `showWho`
    is passed to feedLine.
]]
function M.feed(rec, limit, showWho)
    local list = feeds[rec.kind]
    if not list then return end
    local colored, plain = M.feedLine(rec, showWho)
    table.insert(list, 1, {text = colored, plain = plain, time = rec.time})
    limit = math.max(1, math.min(M.MAX_FEED, limit or M.MAX_FEED))
    for i = #list, limit + 1, -1 do list[i] = nil end
    versions[rec.kind] = versions[rec.kind] + 1
end

--- The live list for 'dealt' or 'taken', newest first. Do not keep it.
function M.lines(kind) return feeds[kind] end

--- Moves whenever that feed gains or loses a line.
function M.version(kind) return versions[kind] end

--- Drop lines older than `lifetime` ms. Oldest are at the end.
function M.prune(kind, lifetime, t)
    local list = feeds[kind]
    t = t or env.now()
    local changed = false
    for i = #list, 1, -1 do
        if t - list[i].time < lifetime then break end
        list[i] = nil
        changed = true
    end
    if changed then versions[kind] = versions[kind] + 1 end
end

function M.clearFeeds()
    for kind, list in pairs(feeds) do
        if list[1] then
            for i = #list, 1, -1 do list[i] = nil end
            versions[kind] = versions[kind] + 1
        end
    end
end

-- ---------------------------------------------------------------------------
-- The damage log
-- ---------------------------------------------------------------------------
local session = {}      -- this session's lines, oldest first
local sessionLower = {} -- the same lines lower-cased once, for the Log tab's filter
local pending = {}      -- lines not yet written to disk
local sessionHeader = false

--- Append a record to the log. The caller decides whether logging is on.
function M.log(rec)
    local line = ('[%s] %s'):format(env.date('%H:%M:%S'), M.logLine(rec))
    session[#session + 1] = line
    sessionLower[#sessionLower + 1] = line:lower()
    if #session > M.MAX_LOG_LINES then
        table.remove(session, 1)
        table.remove(sessionLower, 1)
    end
    if env.dir then pending[#pending + 1] = line end
    return line
end

--- This session's lines, oldest first, and the same lines lower-cased.
--- Do not keep either.
function M.logLines() return session, sessionLower end

function M.clearLog()
    for i = #session, 1, -1 do session[i], sessionLower[i] = nil, nil end
end

--- Today's log file, or nil when the log is memory-only.
function M.logPath()
    if not env.dir then return nil end
    return env.dir .. env.date('%Y-%m-%d') .. '.log'
end

local function ensureDir()
    if type(doesDirectoryExist) == 'function' and not doesDirectoryExist(env.dir) then
        createDirectory(env.dir)
    end
end

--- Write whatever is buffered. Returns the number of lines written, or nil
--- and a message when the file could not be opened (the lines stay queued).
function M.flush()
    if not pending[1] or not env.dir then return 0 end
    ensureDir()
    local path = M.logPath()
    local f, err = io.open(path, 'a')
    if not f then return nil, err end
    if not sessionHeader then
        sessionHeader = true
        f:write(('\n-- session %s --\n'):format(env.date('%H:%M:%S')))
    end
    local n = #pending
    f:write(table.concat(pending, '\n'), '\n')
    f:close()
    for i = n, 1, -1 do pending[i] = nil end
    return n
end

return M
