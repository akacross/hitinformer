--[[
    hitinformer.servers - the servers where hitinformer keeps to what the
    player could see anyway.

    On most servers the hit feed says who you hit and who hit you - a name, an
    id and, for an attacker, how far away they were. That is ordinary on a
    deathmatch server. On a roleplay server it is metagaming: knowing a
    player's name or id at a distance where no nametag would tell you gets
    people banned. So on every server whose name contains an entry of LIST the
    feed never carries a name, an id or an attacker's distance. Everything else
    - damage numbers, the hitmarker, hit sounds, the feed itself, statistics
    and the damage log - works exactly as it does anywhere else.

    THE LIST IS THE AUTHOR'S, NOT THE PLAYER'S

    It is a constant in this file, deliberately: there is no setting, no config
    file and no menu for it, so a player cannot take a server off it. Changing
    it is a code change and a release.

    THE NAME COMES FROM akacross.rp

    sampGetCurrentServerName() answers "" until the gamestate is CONNECTED (3),
    so a single read at load would decide "not listed" for the whole session.
    akacross.rp already re-reads it (rp.tick() in the main loop, once a second
    until a profile is known) and keeps the last name it read, matched or not,
    as rp.serverName(). tick() here only compares that name with the last one
    it decided on. Until a name has been read the server counts as restricted,
    so nothing about another player can be shown before the answer is known.

    rp stops reading once it has recognised the server, so a reconnect from a
    listed server to an unlisted one keeps the restriction until the script
    reloads. That is the safe direction; the other one (unlisted -> listed) is
    picked up, because rp keeps reading while the server is unknown.

    MATCHING is a case-insensitive plain substring, after the server's
    {RRGGBB} colour tags are stripped. Plain, not a pattern, because server
    names are full of the punctuation a pattern would choke on.
]]

local M = { _VERSION = '0.3.0' }  -- 0.3.0: the server name is akacross.rp's, not a read of its own

--[[
    Unity Roleplay covers both "Unity Roleplay [ENG]" and the maintenance name
    "Unity Roleplay [Restarting for Maintenance]". Horizon and Lawless are
    matched on the same single words akacross.rp uses to recognise them.
]]
M.LIST = {'Unity Roleplay', 'Horizon', 'Lawless'}

-- ---------------------------------------------------------------------------
-- Matching
-- ---------------------------------------------------------------------------
local function trim(s) return (s:gsub('^%s+', ''):gsub('%s+$', '')) end

function M.clean(name)
    if type(name) ~= 'string' then return '' end
    return trim((name:gsub('{%x%x%x%x%x%x}', '')))
end

--- match(serverName, list) -> the first entry contained in the name, or nil.
function M.match(serverName, list)
    local hay = M.clean(serverName):lower()
    if hay == '' or type(list) ~= 'table' then return nil end
    for _, entry in ipairs(list) do
        if type(entry) == 'string' then
            local needle = trim(entry):lower()
            if needle ~= '' and hay:find(needle, 1, true) then return entry end
        end
    end
    return nil
end

-- ---------------------------------------------------------------------------
-- Live state
-- ---------------------------------------------------------------------------
local env = {
    list = function() return M.LIST end,
    serverName = function() return nil end,   -- setup{serverName = rpM.serverName}
    onChange = nil,
}

local state = {name = nil, matched = nil, decided = false}

--- setup{serverName =, onChange =, list =}
--- serverName() is the last name akacross.rp read (rpM.serverName); nil until
--- connected. onChange(listed, entry, name) fires whenever the answer changes.
--- `list` exists for the host test; the game always uses M.LIST.
function M.setup(opts)
    for k, v in pairs(opts or {}) do env[k] = v end
    return M
end

local function decide()
    local matched = state.name and M.match(state.name, env.list()) or nil
    local changed = matched ~= state.matched or not state.decided
    state.matched = matched
    state.decided = true
    if changed and env.onChange then pcall(env.onChange, matched ~= nil, matched, state.name) end
end

--- Call from the main loop, after rpM.tick(). A string compare when nothing changed.
function M.tick()
    local okName, name = pcall(env.serverName)
    if not okName then return end
    name = M.clean(name)
    if name == '' or name == state.name then return end
    state.name = name
    decide()
end

--[[
    True on a listed server, and also before the server name is known: until
    then nothing about another player may be shown, so not knowing counts as
    restricted.
]]
function M.restricted() return state.name == nil or state.matched ~= nil end

--- The entry that matched, or nil.
function M.matched() return state.matched end

--- The current server's name (colour tags stripped), or nil before connecting.
function M.name() return state.name end

return M
