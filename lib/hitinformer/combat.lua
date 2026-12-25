--[[
    hitinformer.combat - what just happened, as plain data: records from
    onSendBulletSync (our shots), onSendGiveDamage (dealt) and onSendTakeDamage
    (taken), and the session counters.

    The damage RPC has the real damage but no position; lag-compensated bullet
    sync has the exact hit point but no damage. A dealt record pairs the two
    within PAIR_WINDOW ms, whichever arrives first; the effects read its
    position every frame, so a number already on screen moves onto the hit
    point. Without lag compensation it keeps its body-part bone. No damage is
    ever estimated.

    A record carries the other player's name and id (and an attacker's
    distance) for the feed, which decides via hitinformer.servers whether to
    show them; hitinformer.record never logs them. Only our own shots are read.
    Natives are injected through setup(), so the host test needs no game.
]]

local M = { _VERSION = '0.2.2' }

-- A bullet and a damage RPC for the same player closer together than this
-- are the same hit. One frame apart in practice; 250 ms covers a hitch.
M.PAIR_WINDOW = 250

-- Bullet sync targetType.
M.TARGET_NONE, M.TARGET_PLAYER, M.TARGET_VEHICLE, M.TARGET_OBJECT = 0, 1, 2, 3

M.INVALID_PLAYER = 65535

-- SA-MP body part -> the GTA ped bones (eBoneTag) it covers. A number anchored
-- to a part picks one at random, so torso hits don't stack on one pixel.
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

-- CPed::GetBonePosition(CVector *out, eBoneTag bone, bool updateSkinBones),
-- thiscall at 0x5E4280. The prologue is genuine code in this HOODLUM build (not
-- a DRM detour): mov al,[esp+0xc]; sub esp,0xc. Built lazily, so requiring this
-- module outside the game touches no address.
local boneFn, boneOut
local function defaultBonePosition(ped, bone)
    local game = require('akacross.platform').game   -- 64-bit: ReSAMP's own function
    if game then return game.getBonePosition(ped, bone) end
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
-- Shots and hits come from our bullet sync (sent only with lag compensation);
-- damage totals from the damage RPCs (always sent). `version` moves whenever
-- anything does, so a display rebuilds its strings only when needed.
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
-- shot(data) - one of our bullets (onSendBulletSync's data). data.target is an
-- ffi struct owned by samp.events: the numbers are copied out.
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

-- taken(playerId, damage, weapon, bodypart) -> record, with the attacker's
-- name, id and distance for the feed; no ped (nothing is drawn at the shooter).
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

-- anchor(record) -> x, y, z where a dealt hit is drawn now, or nil: the paired
-- point, else its bone's live position (so a number follows a running player).
function M.anchor(rec)
    if rec.x then return rec.x, rec.y, rec.z end
    if not rec.ped then return nil end
    local ok, x, y, z = pcall(env.bonePosition, rec.ped, rec.bone)
    if ok and x then return x, y, z end
    return nil
end

return M
