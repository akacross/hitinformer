--[[
    hitinformer.effects - what you see and hear on a hit.

      damage numbers   floating text over the player you hit
      hitmarker        a texture on the hit point
      hit sounds       one for damage dealt, one for damage taken

    DRAWN THROUGH akacross.draw, NOT renderFontDrawText IN A LOOP

    1.0.3 called the natives from main() every tick, whether or not anything
    was on screen, and created its fonts with renderCreateFont directly - so
    every Apply in the font tab leaked a D3D font. Here:

      - the draw pass is handed to akacross.draw once; the entry offers it a
        present from onD3DPresent and it runs only while `active()` is true,
        so an idle session costs one comparison a frame;
      - fonts come from akacross.render's refcounted cache (swapFont), so a
        spec that did not change is the same handle and a changed one releases
        the old font exactly once;
      - with the overlay host running, the pass is submitted centrally and
        layered with every other mod's drawing instead of wherever this
        script's present happens to fall.

    QUEUES ARE PRUNED IN THE PASS. 1.0.3 appended forever and re-walked every
    hit of the session each frame.

    POSITIONS ARE READ LIVE. A number anchored to the player follows them, and
    a record paired with its bullet after it was queued (see
    hitinformer.combat) moves onto the exact hit point on the next frame.

    Config is read at call time from the tables handed to setup(), never
    cached, so a config reset that replaces cdata cannot strand this module on
    stale fields.

    THE TEMPLATE. While the settings window is open (setPreview), a sample
    number and hitmarker loop at the aiming crosshair - where a hit lands when
    you aim - drawn with the live settings, so a font, size, colour, motion or
    marker change shows immediately without having to shoot someone.
]]

local M = { _VERSION = '0.2.0' }

local bit = require('bit')
local drawM = require('akacross.draw')
local renderM = require('akacross.render')

local FADE_START = 2000       -- ms a number or marker stays opaque
local FADE_END = 2500         -- ms until it is gone
local RISE_SPEED = 0.06       -- px per ms at 1080p: 1.0.3's one pixel per frame at 60 FPS
local SOUND_VOICES = 3        -- streams per sound, so rapid hits overlap instead of cutting off
local AUDIO_PLAY = 1          -- moonloader.audiostream_state.PLAY

M.PLACE_SCREEN, M.PLACE_PLAYER = 0, 1
M.MOTION_RISE, M.MOTION_STATIC = 0, 1

-- ---------------------------------------------------------------------------
-- Setup
-- ---------------------------------------------------------------------------
local env = {}

--[[
    setup{damage =, sounds =, anchor =, markerPath =, soundPath =,
          now =, project =, onScreen =, exists =, screenHeight =, crosshair =}

    damage, sounds  the config tables (read at call time)
    anchor(rec)     -> x, y, z or nil (hitinformer.combat.anchor)
    markerPath()    -> full path of the selected hitmarker, or nil
    soundPath(file) -> full path of a sound file
    crosshair()     -> screen x, y of the aiming crosshair, for the template
]]
function M.setup(opts)
    env.damage = assert(opts.damage, 'hitinformer.effects: damage config required')
    env.sounds = assert(opts.sounds, 'hitinformer.effects: sounds config required')
    env.anchor = assert(opts.anchor, 'hitinformer.effects: anchor required')
    env.markerPath = opts.markerPath or function() return nil end
    env.soundPath = opts.soundPath or function(file) return file end
    env.now = opts.now or function() return os.clock() * 1000 end
    env.project = opts.project or convert3DCoordsToScreen
    env.onScreen = opts.onScreen or isCharOnScreen
    env.exists = opts.exists or doesCharExist
    env.screenHeight = opts.screenHeight or function() local _, h = getScreenResolution(); return h end
    env.crosshair = opts.crosshair or M.gameCrosshair
    return M
end

--[[
    Where the game draws its aiming crosshair: TheCamera's
    m_f3rdPersonCHairMultX / MultY (0xB6EC14 / 0xB6EC10, gta-reversed
    Camera.h), fractions of the screen that default to 0.53 and 0.4. A value
    outside (0, 1) - an unreadable or zeroed address - falls back to those.
]]
function M.gameCrosshair()
    local sw, sh = getScreenResolution()
    local fx, fy = 0.53, 0.4
    local ok, memory = pcall(require, 'memory')
    if ok and type(memory) == 'table' then
        local okX, x = pcall(memory.getfloat, 0xB6EC14)
        local okY, y = pcall(memory.getfloat, 0xB6EC10)
        if okX and type(x) == 'number' and x > 0 and x < 1 then fx = x end
        if okY and type(y) == 'number' and y > 0 and y < 1 then fy = y end
    end
    return sw * fx, sh * fy
end

-- ---------------------------------------------------------------------------
-- Queues
-- ---------------------------------------------------------------------------
local numbers = {}   -- {rec, time, text, sx, sy, w, wFont}
local markers = {}   -- {rec, time}

local function prune(list, t)
    -- Appended in time order, so the expired ones are at the front.
    local n = #list
    local drop = 0
    while drop < n and t - list[drop + 1].time >= FADE_END do drop = drop + 1 end
    if drop == 0 then return end
    for i = 1, n - drop do list[i] = list[i + drop] end
    for i = n - drop + 1, n do list[i] = nil end
end

local previewOn = false

--- True while anything is still on screen, or the template is showing. The
--- entry's visible predicate.
function M.active()
    return previewOn or numbers[1] ~= nil or markers[1] ~= nil
end

--- Show or hide the template. The entry follows the settings window with it.
function M.setPreview(on) previewOn = on and true or false end

function M.previewing() return previewOn end

function M.clear()
    for i = #numbers, 1, -1 do numbers[i] = nil end
    for i = #markers, 1, -1 do markers[i] = nil end
end

-- ---------------------------------------------------------------------------
-- Sounds
-- ---------------------------------------------------------------------------
local voices = {}   -- path -> {next = i, [1..SOUND_VOICES] = stream}

--- Play a sound file (full path) at volume 0..1. Loaded on first use and kept.
function M.playSound(path, volume)
    if type(path) ~= 'string' or path == '' then return false end
    local set = voices[path]
    if not set then
        if type(loadAudioStream) ~= 'function' then return false end
        set = {next = 1}
        for i = 1, SOUND_VOICES do
            local ok, stream = pcall(loadAudioStream, path)
            set[i] = ok and stream or nil
        end
        voices[path] = set
    end
    local stream = set[set.next]
    set.next = set.next % SOUND_VOICES + 1
    if not stream then return false end
    setAudioStreamVolume(stream, math.max(0, math.min(1, volume or 1)))
    setAudioStreamState(stream, AUDIO_PLAY)
    return true
end

function M.releaseSounds()
    for path, set in pairs(voices) do
        for i = 1, SOUND_VOICES do
            if set[i] then pcall(releaseAudioStream, set[i]) end
        end
        voices[path] = nil
    end
end

-- ---------------------------------------------------------------------------
-- Hits
-- ---------------------------------------------------------------------------
local function roundDamage(d)
    return tostring(math.floor((d or 0) + 0.5))
end

--- A hit we dealt: queue its number and marker, play the dealt sound.
function M.dealt(rec)
    local d, s = env.damage, env.sounds
    if rec.ped then
        if d.Numbers[0] then
            numbers[#numbers + 1] = {rec = rec, time = rec.time, text = roundDamage(rec.damage)}
        end
        if d.Marker[0] then
            markers[#markers + 1] = {rec = rec, time = rec.time}
        end
    end
    if s.Dealt[0] then M.playSound(env.soundPath(s.DealtFile), s.DealtVolume[0]) end
end

--- A hit we took: only a sound. Nothing is drawn at the shooter.
function M.taken(rec)
    local s = env.sounds
    if s.Taken[0] then M.playSound(env.soundPath(s.TakenFile), s.TakenVolume[0]) end
end

-- ---------------------------------------------------------------------------
-- Resources (created and released on the render path only)
-- ---------------------------------------------------------------------------
local font, fontKey, fontGen = nil, nil, -1
local texture, textureDirty = nil, true

--- The damage font changed in the settings; reacquire on the next pass.
function M.fontChanged() fontKey = nil end

--- The hitmarker file changed; reload on the next pass.
function M.markerChanged() textureDirty = true end

local function fontFlags(d)
    return renderM.flags{BOLD = d.FontBold, ITALICS = d.FontItalic,
                         BORDER = d.FontBorder, SHADOW = d.FontShadow}
end

--[[
    The spec is only re-read after fontChanged() or a backend switch: building
    the key string every frame would allocate for a value that changes when
    someone clicks Apply.
]]
local function ensureFont()
    local gen = drawM.generation()
    if fontKey and gen == fontGen then return font end
    local d = env.damage
    local name, size, flags = d.Font, d.FontSize[0], fontFlags(d)
    local key = ('%s|%d|%d'):format(tostring(name), size, flags)
    -- A different backend's handle means nothing to this one: drop it rather
    -- than hand it to swap, which would release it into the wrong cache.
    if gen ~= fontGen then font = nil end
    font = drawM.swapFont(font, name, size, flags)
    if font == nil then font = drawM.acquireFont('Arial', size, flags) end
    fontKey, fontGen = key, gen
    for i = 1, #numbers do numbers[i].w = nil end   -- widths belong to the old face
    return font
end

local function ensureTexture()
    if not textureDirty then return texture end
    textureDirty = false
    if texture ~= nil then drawM.releaseTexture(texture) texture = nil end
    local path = env.markerPath()
    if path then texture = drawM.loadTexture(path) end
    return texture
end

-- ---------------------------------------------------------------------------
-- The draw pass
-- ---------------------------------------------------------------------------
local function alphaFor(age, maxAlpha)
    if age <= FADE_START then return maxAlpha end
    local a = math.floor(maxAlpha * (FADE_END - age) / (FADE_END - FADE_START))
    return a > 0 and a or 0
end

local function to255(f)
    local v = math.floor(f * 255 + 0.5)
    if v < 0 then return 0 elseif v > 255 then return 255 end
    return v
end

local function drawNumbers(t, d)
    local f = ensureFont()
    if f == nil then return end
    local h = drawM.height(f)
    local c = d.Color
    local rgb = to255(c.x) * 65536 + to255(c.y) * 256 + to255(c.z)
    local maxAlpha = to255(c.w)
    local onPlayer = d.Placement[0] == M.PLACE_PLAYER
    local rise = d.Motion[0] == M.MOTION_RISE and RISE_SPEED * env.screenHeight() / 1080 or 0

    for i = 1, #numbers do
        local e = numbers[i]
        local ped = e.rec.ped
        if env.exists(ped) then
            local x, y
            if onPlayer then
                if env.onScreen(ped) then
                    local wx, wy, wz = env.anchor(e.rec)
                    if wx then x, y = env.project(wx, wy, wz) end
                end
            else
                -- Fixed where it first appeared. Taken on the first frame it
                -- is drawn, not when queued, so a bullet that paired a moment
                -- later has already moved the anchor onto the hit point.
                if not e.sx and env.onScreen(ped) then
                    local wx, wy, wz = env.anchor(e.rec)
                    if wx then e.sx, e.sy = env.project(wx, wy, wz) end
                end
                x, y = e.sx, e.sy
            end
            if x then
                local age = t - e.time
                if not e.w then e.w = drawM.measure(f, e.text) end
                drawM.text(f, e.text, x - e.w / 2, y - h / 2 - age * rise,
                    bit.bor(bit.lshift(alphaFor(age, maxAlpha), 24), rgb))
            end
        end
    end
end

local function drawMarkers(t, d)
    local tex = ensureTexture()
    if tex == nil then return end
    local size = d.MarkerSize[0]
    local half = size / 2
    for i = 1, #markers do
        local e = markers[i]
        local ped = e.rec.ped
        if env.exists(ped) and env.onScreen(ped) then
            local wx, wy, wz = env.anchor(e.rec)
            if wx then
                local x, y = env.project(wx, wy, wz)
                drawM.texture(tex, x - half, y - half, size, size, 0,
                    bit.bor(bit.lshift(alphaFor(t - e.time, 255), 24), 0xFFFFFF))
            end
        end
    end
end

local PREVIEW_TEXT = '46'
local PREVIEW_CYCLE = FADE_END + 500   -- ms: one number's life, then a beat of nothing
local previewWidth, previewFont

--- The template: one sample hit at the crosshair, looping, with the live
--- settings. Same geometry as a real hit - the marker centred on the hit
--- point, the number starting on it and rising - so it shows where they go.
local function drawPreview(t, d)
    local x, y = env.crosshair()
    local age = t % PREVIEW_CYCLE
    if age > FADE_END then return end

    if d.Marker[0] then
        local tex = ensureTexture()
        if tex ~= nil then
            local size = d.MarkerSize[0]
            drawM.texture(tex, x - size / 2, y - size / 2, size, size, 0,
                bit.bor(bit.lshift(alphaFor(age, 255), 24), 0xFFFFFF))
        end
    end

    if d.Numbers[0] then
        local f = ensureFont()
        if f ~= nil then
            if previewFont ~= f then previewWidth, previewFont = drawM.measure(f, PREVIEW_TEXT), f end
            local c = d.Color
            local rgb = to255(c.x) * 65536 + to255(c.y) * 256 + to255(c.z)
            local rise = d.Motion[0] == M.MOTION_RISE and RISE_SPEED * env.screenHeight() / 1080 or 0
            drawM.text(f, PREVIEW_TEXT, x - previewWidth / 2, y - drawM.height(f) / 2 - age * rise,
                bit.bor(bit.lshift(alphaFor(age, to255(c.w)), 24), rgb))
        end
    end
end

--- The pass handed to akacross.draw. Runs only while active().
function M.pass()
    local t = env.now()
    prune(numbers, t)
    prune(markers, t)
    local d = env.damage
    if numbers[1] then drawNumbers(t, d) end
    if markers[1] then drawMarkers(t, d) end
    if previewOn then drawPreview(t, d) end
end

--- Script teardown. Sounds only: the D3D font and texture go with the device,
--- and releasing them while it is being torn down is the exposure the exit
--- gate exists to avoid.
function M.shutdown()
    M.clear()
    M.releaseSounds()
end

return M
