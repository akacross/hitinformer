--[[
    hitinformer.combat - what just happened, as plain data.

    Turns the three SA-MP events this mod listens to into records, and keeps
    the session counters:

      onSendBulletSync   a shot WE fired: counted, and when it hit a player its
                         exact world position is held for a moment
      onSendGiveDamage   damage we dealt, as the client reports it
      onSendTakeDamage   damage we took

    PAIRING, AND WHY 1.0.3 COULD NOT DO IT

    The damage RPC carries the real damage but no position. Lag-compensated
    bullet sync carries the exact hit point but no damage. 1.0.3 made the user
    pick one: the exact point with a damage GUESSED from a weapon table, or the
    real damage drawn on a random bone of the body part.

    Here a dealt record takes the damage from the RPC and the position from the
    bullet that hit the same player within PAIR_WINDOW ms, whichever of the two
    arrives first. A record that arrives before its bullet is parked and gets
    the position when the bullet lands, and because the effects read the
    record's position every frame, a damage number already on screen simply
    moves onto the hit point. With lag compensation off there is no bullet
    sync, so the record keeps its body-part bone. No damage is ever estimated.

    WHO, AND WHERE IT MAY GO

    A record carries the other player's name and id (and, for a hit we took,
    how far away the attacker was) because the hit feed shows them on servers
    where that is ordinary. It is the feed's decision, through
    hitinformer.servers, whether they are shown; hitinformer.record never
    writes them to the damage log, on any server. Only our OWN shots are read -
    no other player's bullet sync is listened to at all, which is what removed
    the tracer and the other-player log from 1.0.3.

    Every native is injected through setup(), so the host test runs this with
    no game.
]]

local M = { _VERSION = '0.2.0' }

-- A bullet and a damage RPC for the same player closer together than this
-- are the same hit. One frame apart in practice; 250 ms covers a hitch.
M.PAIR_WINDOW = 250

-- Bullet sync targetType.
M.TARGET_NONE, M.TARGET_PLAYER, M.TARGET_VEHICLE, M.TARGET_OBJECT = 0, 1, 2, 3

M.INVALID_PLAYER = 65535

--[[
    SA-MP body part -> the GTA ped bones (eBoneTag) that part covers. A number
    anchored to a body part sits on one of these, picked at random so a string
    of torso hits does not stack every number on the same pixel.
]]
M.BODYPARTS = {
    [3] = {name = 'torso',     bones = {3, 4, 21, 31}},
    [4] = {name = 'groin',     bones = {1, 2}},
    [5] = {name = 'left arm',  bones = {32, 33, 34, 35, 36}},
    [6] = {name = 'right arm', bones = {22, 23, 24, 25, 26}},
    [7] = {name = 'left leg',  bones = {41, 42, 43, 44}},
    [8] = {name = 'right leg', bones = {51, 52, 53, 54}},
    [9] = {name = 'head',      bones = {5, 6, 7, 8}},
}

local FALLBACK_BONES = M.BODYPARTS[3].bones

-- ---------------------------------------------------------------------------
-- Natives, injected
-- ---------------------------------------------------------------------------
local env = {}

local function defaultNow() return os.clock() * 1000 end

local function defaultPedOf(playerId)
    local ok, found, ped = pcall(sampGetCharHandleBySampPlayerId, playerId)
    if ok and found and doesCharExist(ped) then return ped end
    return nil
end

local function defaultCoords(ped)
    return getCharCoordinates(ped)
end

local function defaultNameOf(playerId)
    local ok, name = pcall(sampGetPlayerNickname, playerId)
    if ok and type(name) == 'string' and name ~= '' then return name end
    return nil
end

local function defaultWeaponName(id)
    local ok, weapons = pcall(require, 'game.weapons')
    local name = ok and type(weapons) == 'table' and weapons.get_name and weapons.get_name(id)
    return name or ('weapon ' .. tostring(id))
end

--[[
    CPed::GetBonePosition(CVector *out, eBoneTag bone, bool updateSkinBones),
    thiscall at 0x5E4280. The prologue was disassembled before this was
    trusted: this gta_sa.exe is a HOODLUM build and some prologues are DRM
    detours, but this one is genuine code (mov al,[esp+0xc]; sub esp,0xc).
    Built lazily so requiring this module outside the game touches no address.
]]
local boneFn, boneOut
local function defaultBonePosition(ped, bone)
    local ffi = require('ffi')
    if not boneFn then
        boneFn = ffi.cast('void (__thiscall*)(void*, float*, int, bool)', 0x5E4280)
        boneOut = ffi.new('float[3]')
    end
    local ptr = getCharPointer(ped)
    if not ptr or ptr == 0 then return nil end
    boneFn(ffi.cast('void*', ptr), boneOut, bone, true)
    return boneOut[0], boneOut[1], boneOut[2]
end

--- setup{now =, pedOf =, coords =, nameOf =, bonePosition =, weaponName =, random =}
--- Anything omitted uses the game's natives.
function M.setup(opts)
    opts = opts or {}
    env.now = opts.now or defaultNow
    env.pedOf = opts.pedOf or defaultPedOf
    env.coords = opts.coords or defaultCoords
    env.nameOf = opts.nameOf or defaultNameOf
    env.bonePosition = opts.bonePosition or defaultBonePosition
    env.weaponName = opts.weaponName or defaultWeaponName
    env.random = opts.random or math.random
    return M
end
M.setup()

-- ---------------------------------------------------------------------------
-- Names
-- ---------------------------------------------------------------------------
function M.bodypartName(id)
    local part = M.BODYPARTS[id]
    return part and part.name or 'body'
end

-- Weapon names are asked for on every hit, so remember them.
local weaponNames = {}
function M.weaponName(id)
    local name = weaponNames[id]
    if not name then
        name = env.weaponName(id)
        weaponNames[id] = name
    end
    return name
end

-- ---------------------------------------------------------------------------
-- Session counters
-- ---------------------------------------------------------------------------
--[[
    Shots and what they hit come from our own bullet sync, which the client
    only sends with lag compensation on. Damage totals come from the damage
    RPCs, which it always sends. `version` moves whenever anything does, so a
    display can rebuild its strings only when there is something new.
]]
local stats

function M.resetStats()
    stats = {
        shots = 0, players = 0, vehicles = 0, missed = 0,
        dealt = 0, taken = 0, version = (stats and stats.version or 0) + 1,
    }
    return stats
end
M.resetStats()

--- The live counters. Read them; do not keep a copy past a resetStats().
function M.stats() return stats end

function M.accuracy()
    if stats.shots == 0 then return 0 end
    return math.min(100, stats.players / stats.shots * 100)
end

-- ---------------------------------------------------------------------------
-- Pairing state
-- ---------------------------------------------------------------------------
local lastShot = {}   -- targetId -> {x, y, z, time, used}
local waiting = {}    -- targetId -> the latest dealt record still without a position

--- Forget everything half-paired, e.g. on a server change.
function M.clear()
    lastShot, waiting = {}, {}
end

local function fresh(t, now)
    return t and now - t <= M.PAIR_WINDOW
end

-- Metres from us to a ped, or nil when either position cannot be read.
local function distanceTo(ped)
    if not ped then return nil end
    local ok, x1, y1, z1 = pcall(env.coords, PLAYER_PED)
    local ok2, x2, y2, z2 = pcall(env.coords, ped)
    if not (ok and ok2 and x1 and x2) then return nil end
    local dx, dy, dz = x2 - x1, y2 - y1, z2 - z1
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

-- ---------------------------------------------------------------------------
-- Events
-- ---------------------------------------------------------------------------
--[[
    shot(data) - one of our bullets (onSendBulletSync's data).

    data.target is an ffi struct owned by samp.events, so the numbers are
    copied out rather than the struct kept.
]]
function M.shot(data)
    local kind = data.targetType
    stats.shots = stats.shots + 1
    if kind == M.TARGET_PLAYER then
        stats.players = stats.players + 1
    elseif kind == M.TARGET_VEHICLE then
        stats.vehicles = stats.vehicles + 1
    else
        stats.missed = stats.missed + 1
    end
    stats.version = stats.version + 1

    if kind ~= M.TARGET_PLAYER then return end
    local id, t = data.targetId, data.target
    local now = env.now()
    local rec = waiting[id]
    if rec and fresh(rec.time, now) then
        -- The RPC beat the bullet: hand the record its position now.
        rec.x, rec.y, rec.z = t.x, t.y, t.z
        waiting[id] = nil
        return
    end
    waiting[id] = nil
    lastShot[id] = {x = t.x, y = t.y, z = t.z, time = now, used = false}
end

--[[
    dealt(playerId, damage, weapon, bodypart) -> record

      kind      'dealt'
      playerId, name   who was hit - for the feed only, never the log
      time      ms, env.now()
      damage    as reported
      weapon, weaponName, bodypart, bodyName
      ped       the target's ped handle, or nil when it is not streamed
      bone      a bone of the body part, the anchor until a position arrives
      x, y, z   the exact hit point once paired (nil until then)
      distance  metres to the target at the moment of the hit, or nil
]]
function M.dealt(playerId, damage, weapon, bodypart)
    local now = env.now()
    local part = M.BODYPARTS[bodypart]
    local bones = part and part.bones or FALLBACK_BONES
    local rec = {
        kind = 'dealt', time = now, damage = damage or 0,
        playerId = playerId, name = env.nameOf(playerId),
        weapon = weapon, weaponName = M.weaponName(weapon),
        bodypart = bodypart, bodyName = M.bodypartName(bodypart),
        bone = bones[env.random(1, #bones)],
    }

    local ped = env.pedOf(playerId)
    rec.ped = ped
    rec.distance = distanceTo(ped)

    local shot = lastShot[playerId]
    if shot and not shot.used and fresh(shot.time, now) then
        rec.x, rec.y, rec.z = shot.x, shot.y, shot.z
        shot.used = true
    else
        waiting[playerId] = rec
    end

    stats.dealt = stats.dealt + rec.damage
    stats.version = stats.version + 1
    return rec
end

--[[
    taken(playerId, damage, weapon, bodypart) -> record. Carries the
    attacker's name, id and distance for the feed; no ped, because nothing is
    ever drawn at the shooter.
]]
function M.taken(playerId, damage, weapon, bodypart)
    local rec = {
        kind = 'taken', time = env.now(), damage = damage or 0,
        playerId = playerId, name = env.nameOf(playerId),
        weapon = weapon, weaponName = M.weaponName(weapon),
        bodypart = bodypart, bodyName = M.bodypartName(bodypart),
    }
    rec.distance = distanceTo(env.pedOf(playerId))
    stats.taken = stats.taken + rec.damage
    stats.version = stats.version + 1
    return rec
end

--[[
    anchor(record) -> x, y, z of where a dealt hit should be drawn right now,
    or nil. The exact point when it was paired, else the live position of its
    bone - live, so a number anchored to a running player follows them.
]]
function M.anchor(rec)
    if rec.x then return rec.x, rec.y, rec.z end
    if not rec.ped then return nil end
    local ok, x, y, z = pcall(env.bonePosition, rec.ped, rec.bone)
    if ok and x then return x, y, z end
    return nil
end

return M
