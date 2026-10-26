--[[
    hitinformer.servers - the servers where the feed never carries a name, an
    id or an attacker's distance (metagaming on roleplay servers gets people
    banned). Everything else works as anywhere.

    The list is a constant, not a setting: changing it is a code change and a
    release.

    The name is akacross.rp's (rp.serverName(), re-read once a second until a
    profile is known, since sampGetCurrentServerName() is "" until connected).
    Until a name has been read the server counts as restricted. rp stops
    reading once it recognises a server, so listed -> unlisted keeps the
    restriction until reload (the safe direction).

    Matching is a case-insensitive plain substring after stripping {RRGGBB}
    tags (server names are full of pattern punctuation).
]]

local M = { _VERSION = '0.3.1' }

-- "Unity Roleplay" covers "[ENG]" and "[Restarting for Maintenance]"; Horizon
-- and Lawless match the words akacross.rp recognises them by.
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

-- True on a listed server, and before the name is known.
function M.restricted() return state.name == nil or state.matched ~= nil end

--- The entry that matched, or nil.
function M.matched() return state.matched end

--- The current server's name (colour tags stripped), or nil before connecting.
function M.name() return state.name end

return M
