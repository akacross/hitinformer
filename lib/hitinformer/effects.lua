--[[
    hitinformer.effects - damage numbers over the player you hit, a hitmarker
    texture on the hit point, and dealt/taken hit sounds.

      - The draw pass is handed to akacross.draw once; the entry offers it a
        present from onD3DPresent and it runs only while `active()` is true.
        With the overlay host running it is submitted centrally and layered
        with every other mod's drawing.
      - Fonts come from akacross.render's refcounted cache (swapFont): an
        unchanged spec is the same handle, a changed one releases the old once.
      - Queues are pruned in the pass. Positions are read live, so a record
        paired with its bullet after queueing moves onto the hit point.
      - Stacked (Damage.Stack): one number and one marker per player, the
        number adding up while the hits keep coming. One per hit put dozens on
        screen in a burst, and every one is redrawn each frame.
      - Config is read at call time from the tables given to setup(), so a reset
        that replaces cdata can't strand this module.
      - While the settings window is open (setPreview), a sample number and
        hitmarker loop at the aiming crosshair with the live settings.
]]

local M = { _VERSION = '0.4.1' }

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

-- The game's aiming crosshair: TheCamera's m_f3rdPersonCHairMultX / MultY
-- (0xB6EC14 / 0xB6EC10, gta-reversed Camera.h), screen fractions defaulting to
-- 0.53 and 0.4; a value outside (0, 1) falls back to those.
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

-- A file's voice pool, loaded on first use and kept.
local function pool(path)
    local set = voices[path]
    if set or type(loadAudioStream) ~= 'function' then return set end
    set = {next = 1}
    for i = 1, SOUND_VOICES do
        local ok, stream = pcall(loadAudioStream, path)
        set[i] = ok and stream or nil
    end
    voices[path] = set
    return set
end

local function releasePool(path)
    local set = voices[path]
    if not set then return end
    for i = 1, SOUND_VOICES do
        if set[i] then pcall(releaseAudioStream, set[i]) end
    end
    voices[path] = nil
end

--- Play a sound file (full path) at volume 0..1.
function M.playSound(path, volume)
    if type(path) ~= 'string' or path == '' then return false end
    local set = pool(path)
    if not set then return false end
    local stream = set[set.next]
    set.next = set.next % SOUND_VOICES + 1
    if not stream then return false end
    setAudioStreamVolume(stream, math.max(0, math.min(1, volume or 1)))
    setAudioStreamState(stream, AUDIO_PLAY)
    return true
end

--- Load the selected dealt and taken sounds now: loading a file stalls the
--- frame, so it happens at startup or in the menu, not on a hit. A pool no
--- longer selected is released.
function M.preloadSounds()
    local s, keep = env.sounds, {}
    for _, file in ipairs({s.DealtFile, s.TakenFile}) do
        local path = env.soundPath(file)
        if type(path) == 'string' and path ~= '' then
            keep[path] = true
            pool(path)
        end
    end
    for path in pairs(voices) do
        if not keep[path] then releasePool(path) end
    end
end

function M.releaseSounds()
    for path in pairs(voices) do releasePool(path) end
end

-- ---------------------------------------------------------------------------
-- Hits
-- ---------------------------------------------------------------------------
local function roundDamage(d)
    return tostring(math.floor((d or 0) + 0.5))
end

-- Takes ped's entry out of the list if it is still showing at t, keeping the
-- rest in time order. -> the entry, or nil.
local function take(list, ped, t)
    for i = #list, 1, -1 do
        local e = list[i]
        if e.rec.ped == ped then
            if t - e.time >= FADE_END then return nil end
            table.remove(list, i)
            return e
        end
    end
end

--- A hit we dealt: queue its number and marker, play the dealt sound.
function M.dealt(rec)
    local d, s = env.damage, env.sounds
    if rec.ped then
        local stack = d.Stack ~= nil and d.Stack[0]
        if d.Numbers[0] then
            local total = rec.damage or 0
            local old = stack and take(numbers, rec.ped, rec.time)
            if old then total = total + old.total end
            numbers[#numbers + 1] = {rec = rec, time = rec.time, total = total, text = roundDamage(total)}
        end
        if d.Marker[0] then
            if stack then take(markers, rec.ped, rec.time) end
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

-- The spec is re-read only after fontChanged() or a backend switch, not built
-- every frame.
local function ensureFont()
    local gen = drawM.generation()
    if fontKey and gen == fontGen then return font end
    local d = env.damage
    local name, size, flags = d.Font, d.FontSize[0], fontFlags(d)
    local key = ('%s|%d|%d'):format(tostring(name), size, flags)
    -- another backend's handle means nothing here: drop it rather than release
    -- it into the wrong cache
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

-- What the last prime was drawn for: the backend generation and whether the
-- overlay host drew it (it loads its own copies).
local primedFor

local function primeKey()
    return drawM.generation() * 2 + (drawM.centralReady() and 1 or 0)
end

--- True while the font and the hitmarker are not ready on this backend: not
--- drawn yet, or the font still waits for its bake (which needs the pass running).
function M.cold()
    return textureDirty or not fontKey or primedFor ~= primeKey()
        or (drawM.pending ~= nil and drawM.pending())
end

-- Draws the font's digits and the hitmarker once, invisibly, so whoever draws
-- them (this backend or the overlay host) has them loaded before a hit.
local function prime()
    local f, tex = ensureFont(), ensureTexture()
    if f ~= nil then drawM.text(f, '0123456789', 0, 0, 0) end
    if tex ~= nil then drawM.texture(tex, 0, 0, 1, 1, 0, 0) end
    primedFor = primeKey()
end

--- Lets go of the font and the hitmarker on the backend that made them, before
--- akacross.draw switches; the next pass makes and primes them again.
function M.releaseResources()
    if font ~= nil then drawM.releaseFont(font) end
    if texture ~= nil then drawM.releaseTexture(texture) end
    font, fontKey, texture, textureDirty, primedFor = nil, nil, nil, true, nil
    for i = 1, #numbers do numbers[i].w = nil end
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

-- Whole pixels: a frame is "changed" for the overlay only when something moved
-- a visible pixel (the camera's sub-pixel drift alone resent the packet), and
-- text on a pixel is sharper.
local function px(v) return math.floor(v + 0.5) end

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
                -- fixed where it first appears, taken on the first drawn frame so
                -- a bullet that paired later has already moved the anchor
                if not e.sx and env.onScreen(ped) then
                    local wx, wy, wz = env.anchor(e.rec)
                    if wx then e.sx, e.sy = env.project(wx, wy, wz) end
                end
                x, y = e.sx, e.sy
            end
            if x then
                local age = t - e.time
                if not e.w then e.w = drawM.measure(f, e.text) end
                drawM.text(f, e.text, px(x - e.w / 2), px(y - h / 2 - age * rise),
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
                drawM.texture(tex, px(x - half), px(y - half), size, size, 0,
                    bit.bor(bit.lshift(alphaFor(t - e.time, 255), 24), 0xFFFFFF))
            end
        end
    end
end

local PREVIEW_TEXT = '46'
local PREVIEW_CYCLE = FADE_END + 500   -- ms: one number's life, then a beat of nothing
local previewWidth, previewFont

--- The template: one sample hit at the crosshair, looping, with the live
--- settings and the same geometry as a real hit.
local function drawPreview(t, d)
    local x, y = env.crosshair()
    local age = t % PREVIEW_CYCLE
    if age > FADE_END then return end

    if d.Marker[0] then
        local tex = ensureTexture()
        if tex ~= nil then
            local size = d.MarkerSize[0]
            drawM.texture(tex, px(x - size / 2), px(y - size / 2), size, size, 0,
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
            drawM.text(f, PREVIEW_TEXT, px(x - previewWidth / 2), px(y - drawM.height(f) / 2 - age * rise),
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
    if M.cold() then prime() end
    if numbers[1] then drawNumbers(t, d) end
    if markers[1] then drawMarkers(t, d) end
    if previewOn then drawPreview(t, d) end
end

--- Script teardown. Sounds only: the D3D font and texture go with the device,
--- and releasing them during teardown is what the exit gate avoids.
function M.shutdown()
    M.clear()
    M.releaseSounds()
end

return M
