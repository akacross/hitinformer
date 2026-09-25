script_name("hitinformer")
script_description("Damage numbers, hitmarkers, hit sounds, a hit feed and accuracy stats - kept off on roleplay servers.")
script_version("2.0.0")
script_authors("akacross")
script_url("https://akacross.net/")

--[[
    hitinformer - what your shots did, for deathmatch.

    Based on Musaigen's "Absolute Damage Informer" 1.0.3 (2019): the idea and
    the feature set are his. This is a rewrite from scratch on the shared
    akacross runtime - none of the original's code, sounds or images are used.
    Notes below that mention "1.0.3" describe how the original behaved and why
    this one differs.

    Copyright (C) 2026 akacross. GPL-3.0, see LICENSE.

    WHAT IT SHOWS

      damage numbers   over the player you hit, fading out
      hitmarker        on the point your bullet hit
      hit sounds       one for damage dealt, one for damage taken
      hit feed         two small overlays: the hits you dealt and the hits you took,
                       with who (not on roleplay servers - see below)
      statistics       accuracy, shots and damage for the session
      damage log       this session in the Log tab, and logs\hitinformer\<date>.log

    WHAT 1.0.3 HAD THAT IS GONE, ON PURPOSE

      bullet tracers   lines from where OTHER players fired. That is position
                       information the game does not give you.
      names in the log every log line named the player and their id, and it
                       could log hits between two other players. The damage
                       log here records how much, with what and where on the
                       body - never who, on any server.

    ROLEPLAY SERVERS

    The hit feed says who you hit and who hit you (name[id], and how far away
    an attacker was) - ordinary on a deathmatch server, metagaming on a
    roleplay one, where knowing a player's name or id at a distance gets
    people banned. On the servers in hitinformer.servers' LIST (Unity
    Roleplay, Horizon, Lawless) the feed leaves all of that out; everything
    else works as usual. The list is fixed in code, not a setting.

    FILES

      moonloader\hitinformer.lua                 this entry
      moonloader\lib\hitinformer\                combat, effects, record, servers, settings
      moonloader\config\hitinformer\             settings (json, akacross.config)
      moonloader\resource\hitmarkers\            hitmarker images (png)
      moonloader\resource\audio\hitsounds\       hit sounds (mp3, wav, ogg)
      moonloader\logs\hitinformer\               the damage log, one file per day

    SHAPE

    The plain entry shape of snipertoys and sensitivity (a REQUIRED list, no
    self-heal downloader - this mod has no release repo yet), with the UI stack
    of driving and wanted: akacross.window for the menu and the overlays,
    akacross.style for the look, akacross.cursor for the pointer, the shared
    Interface tab and font atlas, and akacross.draw for the native damage
    numbers and hitmarkers.

    Split by the question each file answers:

      hitinformer.lua            config, windows, events, commands, lifecycle
      lib/hitinformer/combat     what just happened (records, pairing, stats)
      lib/hitinformer/effects    what you see and hear on a hit (native pass)
      lib/hitinformer/record     what is kept (the feeds, the damage log)
      lib/hitinformer/servers    where this mod stays off
      lib/hitinformer/settings   the settings tabs
]]

local thisScriptRef = thisScript()
local scriptName    = thisScriptRef.name
local scriptVersion = tostring(thisScriptRef.version or '')
if scriptVersion == '' then scriptVersion = '2.0.0' end
local shortName     = "hinfo"
local REPO_URL      = "https://gitlab.com/akacross/hitinformer"

-- Exit gate. Set true in onScriptTerminate so the OnFrame and the native pass
-- stop before the D3D teardown - docs/CRASH_ANALYSIS.md, the same family of
-- faults driving.lua and carbCrosshair.lua guard against.
local terminating = false

-- ---------------------------------------------------------------------------
-- Dependencies
-- ---------------------------------------------------------------------------
--[[
    One tier, all required. The settings window is the only way to configure
    this mod and half of what it draws is ImGui (the feed and the statistics),
    so a half-present UI stack would leave a mod that runs but cannot be
    reached. It names the missing file and stays down instead.
]]
local REQUIRED = {
    {'moonloader',             'lib/moonloader.lua'},
    {'ffi',                    'ffi (LuaJIT)'},
    {'samp.events',            'lib/samp/events.lua'},
    {'game.weapons',           'lib/game/weapons.lua'},
    {'akacross.config',        'lib/akacross/config.lua'},
    {'akacross.chat',          'lib/akacross/chat.lua'},
    {'akacross.mimgui',        'lib/akacross/mimgui/init.lua'},
    {'akacross.scale',         'lib/akacross/scale.lua'},
    {'akacross.window',        'lib/akacross/window.lua'},
    {'akacross.cursor',        'lib/akacross/cursor.lua'},
    {'akacross.notifications', 'lib/akacross/notifications.lua'},
    {'akacross.style',         'lib/akacross/style.lua'},
    {'akacross.ui',            'lib/akacross/ui.lua'},
    {'akacross.interface',     'lib/akacross/interface.lua'},
    {'akacross.imgui_funcs',   'lib/akacross/imgui_funcs.lua'},
    {'akacross.font_atlas',    'lib/akacross/font_atlas.lua'},
    {'akacross.draw',          'lib/akacross/draw.lua'},
    {'hitinformer.combat',     'lib/hitinformer/combat.lua'},
    {'hitinformer.effects',    'lib/hitinformer/effects.lua'},
    {'hitinformer.record',     'lib/hitinformer/record.lua'},
    {'hitinformer.servers',    'lib/hitinformer/servers.lua'},
    {'hitinformer.settings',   'lib/hitinformer/settings.lua'},
}

local mods = {}
for _, dep in ipairs(REQUIRED) do
    local ok, mod = pcall(require, dep[1])
    if not ok or (type(mod) ~= 'table' and type(mod) ~= 'function') then
        print(("[%s] cannot start - %s is missing or broken: %s")
            :format(shortName:upper(), dep[2], tostring(mod)))
        return
    end
    mods[dep[1]] = mod
end

local sampev       = mods['samp.events']
local configM      = mods['akacross.config']
local chatM        = mods['akacross.chat']
local imgui        = mods['akacross.mimgui']
local scaleM       = mods['akacross.scale']
local windowM      = mods['akacross.window']
local cursorM      = mods['akacross.cursor']
local notification = mods['akacross.notifications']
local styleM       = mods['akacross.style']
local uiM          = mods['akacross.ui']
local interfaceM   = mods['akacross.interface']
local imgui_funcs  = mods['akacross.imgui_funcs']
local fontAtlasM   = mods['akacross.font_atlas']
local drawM        = mods['akacross.draw']
local combatM      = mods['hitinformer.combat']
local effectsM     = mods['hitinformer.effects']
local recordM      = mods['hitinformer.record']
local serversM     = mods['hitinformer.servers']
local settingsM    = mods['hitinformer.settings']

local new = imgui.new

-- ---------------------------------------------------------------------------
-- Chat and log
-- ---------------------------------------------------------------------------
local C = chatM.colors
local CLR_GREEN, CLR_YELLOW, CLR_RED, CLR_BLUE = C.green, C.yellow, C.red, C.blue
local say, log, L = chatM.helpers(scriptName, shortName) -- log/L: logs\akacross.log

-- ---------------------------------------------------------------------------
-- Paths
-- ---------------------------------------------------------------------------
local WORK       = getWorkingDirectory()
local MARKER_DIR = WORK .. '\\resource\\hitmarkers\\'
local SOUND_DIR  = WORK .. '\\resource\\audio\\hitsounds\\'
local LOG_DIR    = WORK .. '\\logs\\hitinformer\\'

-- ---------------------------------------------------------------------------
-- Config
-- ---------------------------------------------------------------------------
--[[
    Read at call time by lib/hitinformer/settings as globals, the way every
    settings module in this family reads its entry's config.

    File names are plain Lua strings (Damage.Font, MarkerFile, DealtFile ...),
    not indexes into a folder listing as in 1.0.3: adding one image to the
    folder used to silently change which one was selected.
]]
Settings = {
    Enable  = new.bool(true),       -- the master switch (the card toggles it)
    Log     = new.bool(true),       -- the damage log: Log tab and the daily file
    uiScale = new.float[1](1.0),
}

Damage = {
    Numbers    = new.bool(true),
    Placement  = new.int(effectsM.PLACE_SCREEN),
    Motion     = new.int(effectsM.MOTION_RISE),
    Font       = 'Arial',
    FontSize   = new.int(12),
    FontBold   = new.bool(true),
    FontItalic = new.bool(false),
    FontBorder = new.bool(true),
    FontShadow = new.bool(false),
    Color      = imgui.ImVec4(1.0, 1.0, 1.0, 1.0),
    Marker     = new.bool(true),
    MarkerFile = 'cross.png',
    MarkerSize = new.int(20),
}

Sounds = {
    Dealt       = new.bool(true),
    DealtFile   = 'tick.wav',
    DealtVolume = new.float[1](1.0),
    Taken       = new.bool(true),
    TakenFile   = 'thud.wav',
    TakenVolume = new.float[1](1.0),
}

--[[
    The two feeds and the statistics are ImGui overlays in the window
    registry: each is dragged into place while the settings window is open,
    like driving's speedometer and the wanted list. Scale rides the resolution
    factor and never the UI-scale slider, the same rule wanted's OverlayScale
    follows.
]]
Overlays = {
    Dealt           = new.bool(false),
    Taken           = new.bool(false),
    Stats           = new.bool(false),
    Lines           = new.int(4),
    Duration        = new.float[1](3.0),
    Scale           = new.float[1](1.0),
    ShowBackground  = new.bool(true),
    BackgroundColor = imgui.ImVec4(0.03, 0.04, 0.06, 0.55),
    Rounding        = new.float[1](6.0),
    -- Who: name[id], and an attacker's distance. Never on a listed server.
    Names           = new.bool(true),
}

local screenX, screenY = getScreenResolution()
screenRes = imgui.ImVec2(screenX, screenY) -- global: akacross.scale reads it

Windows = {
    positions = {
        Settings = imgui.ImVec2(screenRes.x / 2, screenRes.y / 2),
        Dealt    = imgui.ImVec2(screenRes.x - 24, screenRes.y * 0.36),
        Taken    = imgui.ImVec2(screenRes.x - 24, screenRes.y * 0.52),
        Stats    = imgui.ImVec2(24, screenRes.y * 0.66),
    },
    states = {
        -- not persisted open: a settings window that reopens itself every
        -- launch is a nuisance, and it is one command away
        Settings = new.bool(false),
    },
}

-- register() must see the defaults: cjc snapshots them for reset on first load
local cfg = configM.open('hitinformer')
    :register('settings', Settings)
    :register('damage', Damage)
    :register('sounds', Sounds)
    :register('overlays', Overlays)
    :register('windows', Windows)
cfg:load()

local function clampNumber(v, lo, hi, fallback)
    if type(v) ~= 'number' or v ~= v then return fallback end
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

--- Hand-edited or older files: keep every value inside what the menu can set.
local function sanitizeConfig()
    Damage.FontSize[0]      = clampNumber(Damage.FontSize[0], 8, 40, 12)
    Damage.MarkerSize[0]    = clampNumber(Damage.MarkerSize[0], 8, 64, 20)
    Damage.Placement[0]     = clampNumber(Damage.Placement[0], 0, 1, 0)
    Damage.Motion[0]        = clampNumber(Damage.Motion[0], 0, 1, 0)
    Sounds.DealtVolume[0]   = clampNumber(Sounds.DealtVolume[0], 0, 1, 1)
    Sounds.TakenVolume[0]   = clampNumber(Sounds.TakenVolume[0], 0, 1, 1)
    Overlays.Lines[0]       = clampNumber(Overlays.Lines[0], 1, recordM.MAX_FEED, 4)
    Overlays.Duration[0]    = clampNumber(Overlays.Duration[0], 1, 10, 3)
    Overlays.Scale[0]       = clampNumber(Overlays.Scale[0], 0.4, 3.0, 1)
    Overlays.Rounding[0]    = clampNumber(Overlays.Rounding[0], 0, 12, 6)
    Settings.uiScale[0]     = clampNumber(Settings.uiScale[0], 0.5, 2.0, 1)
    if type(Damage.Font) ~= 'string' or Damage.Font == '' then Damage.Font = 'Arial' end
end
sanitizeConfig()
Windows.states.Settings[0] = false

-- Saved shortly after the last change rather than on every slider tick.
local SAVE_DELAY = 1.0
local cfgDirtyAt = nil

local function saveConfig()
    cfgDirtyAt = nil
    cfg:save()
end

local function markDirty() cfgDirtyAt = os.clock() end

-- ---------------------------------------------------------------------------
-- Folders
-- ---------------------------------------------------------------------------
local function listFiles(dir, patterns)
    local out = {}
    for _, pattern in ipairs(patterns) do
        local handle, name = findFirstFile(dir .. pattern)
        if handle then
            while name do
                out[#out + 1] = name
                name = findNextFile(handle)
            end
            findClose(handle)   -- 1.0.3 never reached this and leaked the handle
        end
    end
    table.sort(out, function(a, b) return a:lower() < b:lower() end)
    return out
end

local soundFiles, markerFiles = {}, {}

local function contains(list, name)
    for _, v in ipairs(list) do if v == name then return true end end
    return false
end

--- Read both folders. A selection whose file is gone moves to the first file
--- there is, rather than pointing at nothing.
local function rescan()
    for _, dir in ipairs({MARKER_DIR, SOUND_DIR}) do
        if not doesDirectoryExist(dir) then createDirectory(dir) end
    end
    soundFiles = listFiles(SOUND_DIR, {'*.mp3', '*.wav', '*.ogg'})
    markerFiles = listFiles(MARKER_DIR, {'*.png'})
    if markerFiles[1] and not contains(markerFiles, Damage.MarkerFile) then Damage.MarkerFile = markerFiles[1] end
    if soundFiles[1] and not contains(soundFiles, Sounds.DealtFile) then Sounds.DealtFile = soundFiles[1] end
    if soundFiles[1] and not contains(soundFiles, Sounds.TakenFile) then Sounds.TakenFile = soundFiles[1] end
    effectsM.markerChanged()
end

-- ---------------------------------------------------------------------------
-- The gate
-- ---------------------------------------------------------------------------
--- Everything this mod does is behind the master switch.
local function allowed()
    return Settings.Enable[0]
end

--[[
    Whether a feed line may say who: the player's toggle, and not a listed
    server. serversM.restricted() is also true before the server name is
    known, so nothing about another player is shown until it is.
]]
local function showWho()
    return Overlays.Names[0] and not serversM.restricted()
end

local function clearScreen()
    effectsM.clear()
    recordM.clearFeeds()
end

-- ---------------------------------------------------------------------------
-- Modules
-- ---------------------------------------------------------------------------
recordM.setup{dir = LOG_DIR}

serversM.setup{
    onChange = function(listed, entry, name)
        if listed then
            -- lines already on screen may carry names from the last server
            recordM.clearFeeds()
            log(("server %q matches %q - names and ids stay out of the feed"):format(name or '?', entry or '?'))
        else
            log(("server %q is not a listed roleplay server"):format(name or '?'))
        end
    end,
}

effectsM.setup{
    damage = Damage,
    sounds = Sounds,
    anchor = combatM.anchor,
    markerPath = function()
        local path = MARKER_DIR .. tostring(Damage.MarkerFile)
        return doesFileExist(path) and path or nil
    end,
    soundPath = function(file) return SOUND_DIR .. tostring(file) end,
}

settingsM.setup{
    effects = effectsM,
    record = recordM,
    combat = combatM,
    servers = serversM,
    files = function() return soundFiles, markerFiles end,
    rescan = rescan,
    soundPath = function(file) return SOUND_DIR .. tostring(file) end,
    markerDir = MARKER_DIR,
    soundDir = SOUND_DIR,
    markDirty = markDirty,
    version = scriptVersion,
    url = REPO_URL,
    relative = function(path)
        if path:sub(1, #WORK + 1):lower() == (WORK .. '\\'):lower() then return path:sub(#WORK + 2) end
        return path
    end,
}

-- ---------------------------------------------------------------------------
-- Theme and fonts
-- ---------------------------------------------------------------------------
--[[
    The accent pair: live marks bright, resting fills dim (akacross.style 0.5.0
    takes both). A warm red rather than the cyan driving and sensitivity share,
    because this is the mod that is about being hit. The dim half is the bright
    one x 0.52 per channel, the rule autobind uses to derive its own.
]]
local ACCENT     = {0xE8 / 255, 0x5D / 255, 0x4F / 255}   -- #E85D4F
local ACCENT_DIM = {0x79 / 255, 0x30 / 255, 0x29 / 255}   -- #793029
local TITLEBAR_FILL = imgui.ImVec4(0x1A / 255, 0x20 / 255, 0x29 / 255, 1.0)  -- #1A2029, the family's bar

local UI_FONT_PX = 14.0

--[[
    Two faces from one file: `menu` follows the UI-scale slider, `overlay` (the
    feed and the statistics) follows the resolution factor times
    Overlays.Scale, so a bigger menu does not drag the overlays up with it.
    Order is load-bearing: ImGui draws with Fonts[0], which must be the menu.
]]
local function overlayFontPx()
    return math.max(8, UI_FONT_PX * scaleM.auto() * Overlays.Scale[0])
end

local fontPaths = {
    WORK .. '\\resource\\fonts\\SamsungSans-Medium.ttf',
    getFolderPath(0x14) .. '\\trebucbd.ttf', -- CSIDL_FONTS, autobind's fallback
}
local fontDefaultPath

local fontData, bakeFonts = fontAtlasM.faceSet{
    newFloat = new.float,
    order = {'menu', 'overlay'},
    sizes = {
        menu = function() return scaleM.font(UI_FONT_PX) end,
        overlay = overlayFontPx,
    },
    path = function() return fontDefaultPath end,
    after = function(_, _, size)
        if uiM.available then
            imgui_funcs.loadFontIcons(true, size, uiM.minRange, uiM.maxRange, uiM.iconFont)
        end
    end,
}

-- Moves on every atlas bake, so overlay line widths measured against the old
-- faces are measured again.
local atlasGeneration = 0

local fontAtlas = fontAtlasM.new{
    imgui = imgui,
    scale = scaleM,
    label = shortName:upper(),
    build = bakeFonts,
}

local windows   -- forward: commitUIScale resizes it

local function rebuildFontAtlas()
    local ok = fontAtlas:rebuild()
    atlasGeneration = atlasGeneration + 1
    return ok
end

-- Set from the Interface tab; the atlas re-bake is D3D work and must run in
-- the OnFrame before-frame hook, never from a lua_thread.
local uiScaleDirty = false
local function commitUIScale()
    scaleM.recompute(Settings.uiScale[0])
    rebuildFontAtlas()
    styleM.apply(ACCENT, ACCENT_DIM)
    if windows then windows:buildSizes() end
end

-- Tab labels carry icons, and whether icons exist is only settled here.
local TABS

imgui.OnInitialize(function()
    imgui.GetIO().IniFilename = nil

    -- Seed the scale, fold in the OS DPI, THEN record what the atlas bakes at;
    -- the other order applies DPI twice (see wanted.lua).
    scaleM.recompute(Settings.uiScale[0])
    local okDpi, d = pcall(function() return imgui.GetDpiScale() end)
    scaleM.setDpi(okDpi and d or 1.0)
    fontAtlas:seed()
    imgui.GetIO().FontGlobalScale = 1.0

    fontDefaultPath = fontAtlasM.firstExisting(fontPaths)
    if not fontDefaultPath then
        L.warn("no usable font found; menus will draw with the default face")
    end
    -- A full rebuild, not an append: mimgui has already added its own font as
    -- Fonts[0], and appending would leave every menu drawn in it.
    rebuildFontAtlas()
    if not uiM.available then
        L.warn("icons unavailable - %s", uiM.unavailableReason() or 'unknown reason')
    end

    styleM.apply(ACCENT, ACCENT_DIM)
end)

-- ---------------------------------------------------------------------------
-- Windows
-- ---------------------------------------------------------------------------
local mousePos = imgui.ImVec2(0, 0)
local noBackground = imgui.ImVec4(0, 0, 0, 0)
local overlayMinSize = imgui.ImVec2(0, 0)
local overlayPadding = imgui.ImVec2(8, 6)

windows = windowM.new{
    screenRes = screenRes,
    mousePos = mousePos,
    -- The registry's own bar with the family's dark fill (see driving.lua).
    onTitleBar = function(name, title)
        local e = windows and windows:get(name)
        if not e then return end
        local h = e.titlebarHeight and e.titlebarHeight[0]
        styleM.titleBar{
            title = title,
            color = TITLEBAR_FILL,
            scaledHeight = (h and h > 0) and h or nil,
            onClose = function() e.open[0] = false end,
        }
    end,
}

-- ---- the status card ------------------------------------------------------
--[[
    Three facts decide whether anything happens, and the tabs can show only the
    first: the master switch, a listed roleplay server, and not being connected
    yet. Strings are cached on the value that decides them - style.card calls
    these every frame.
]]
local cardCache = {titleFor = nil, title = '', rightFor = nil, right = '', statusFor = nil, status = ''}

local function cardTitle()
    local key = Settings.Enable[0] and 'on' or 'off'
    if cardCache.titleFor ~= key then
        cardCache.titleFor = key
        cardCache.title = key == 'on' and 'HIT INFORMER ON' or 'HIT INFORMER OFF'
    end
    return cardCache.title
end

local function cardRight()
    local s = combatM.stats()
    if cardCache.rightFor ~= s.version then
        cardCache.rightFor = s.version
        cardCache.right = s.shots > 0
            and ('accuracy %d%%'):format(math.floor(combatM.accuracy() + 0.5))
            or ('dealt %s'):format(recordM.damageText(s.dealt))
    end
    return cardCache.right
end

local function cardStatus()
    local name, matched = serversM.name(), serversM.matched()
    local key = tostring(Settings.Enable[0]) .. '|' .. tostring(name) .. '|' .. tostring(matched)
    if cardCache.statusFor ~= key then
        cardCache.statusFor = key
        if not Settings.Enable[0] then
            cardCache.status = 'Switched off - click the title to turn it on'
        elseif matched then
            cardCache.status = ('Roleplay server (%s): names and ids stay out of the feed'):format(matched)
        elseif name then
            cardCache.status = 'Running'
        else
            cardCache.status = 'Waiting for a server connection'
        end
    end
    return cardCache.status
end

local function setEnabled(on)
    Settings.Enable[0] = on and true or false
    if not Settings.Enable[0] then clearScreen() end
    markDirty()
end

local CARD = {
    title = cardTitle,
    right = cardRight,
    status = cardStatus,
    tooltip = 'Click to switch Hit Informer on or off.',
    onClick = function() setEnabled(not Settings.Enable[0]) end,
}

-- ---- the settings window --------------------------------------------------
-- The Feed tab is the tallest; 600 leaves it ~20px above the footer at 1.00x
-- (moondev), the room the other menus in the family get.
local SETTINGS_DESIGN = {w = 660, h = 600}
local bodySize = styleM.tabBodySize

local INTERFACE_OPTS = {
    uiScale = Settings.uiScale,
    onApply = function() markDirty(); uiScaleDirty = true end,
    overlays = {
        {label = 'Overlay text', id = 'hiOverlayScale', cdata = Overlays.Scale, min = 0.5, max = 2.5,
         tooltip = 'Size of the hit feed and statistics text, on top of the automatic resolution scaling.',
         onCommit = function() markDirty(); uiScaleDirty = true end},
    },
    factors = {
        {label = 'Menus', value = scaleM.get},
        {label = 'Overlays', value = function() return scaleM.auto() * Overlays.Scale[0] end},
    },
    notes = {
        'Apply rebuilds the font atlas once at the selected size.',
        'Damage numbers use their own font, set on the Damage tab.',
    },
}

local function buildTabs()
    TABS = settingsM.tabs()
    TABS[#TABS + 1] = {
        id = 'iface',
        label = (uiM.icon('SLIDERS_H') ~= '' and (uiM.icon('SLIDERS_H') .. '  ') or '') .. 'Interface',
        draw = function()
            -- Re-pointed each frame: a config reset may hand back new cdata.
            INTERFACE_OPTS.uiScale = Settings.uiScale
            INTERFACE_OPTS.overlays[1].cdata = Overlays.Scale
            interfaceM.render(INTERFACE_OPTS)
        end,
    }
    TABS[#TABS + 1] = settingsM.aboutTab()
end

--[[
    Point the registry back at the config's cdata after a reset. cjc normally
    copies in place, but its fallback path replaces the object, and a window
    holding the old one keeps drawing detached from its own settings.
]]
local function rebindWindowConfig()
    local map = {
        ['Hit Informer'] = {'Settings', Windows.states.Settings},
        ['Damage dealt'] = {'Dealt', Overlays.Dealt},
        ['Damage taken'] = {'Taken', Overlays.Taken},
        ['Hit statistics'] = {'Stats', Overlays.Stats},
    }
    for name, v in pairs(map) do
        local e = windows:get(name)
        if e then
            e.pos = Windows.positions[v[1]]
            e.open = v[2]
        end
    end
end

local function resetToDefaults()
    local keptX, keptY = Windows.positions.Settings.x, Windows.positions.Settings.y
    cfg:reset()
    sanitizeConfig()
    interfaceM.resync(Settings.uiScale)
    rebindWindowConfig()
    Windows.positions.Settings.x, Windows.positions.Settings.y = keptX, keptY
    Windows.states.Settings[0] = true
    rescan()
    effectsM.fontChanged()
    uiScaleDirty = true
    windows:buildSizes()
    saveConfig()
    notification.Notification(scriptName, "Settings reset to defaults.", "warn", 6.0)
end

windows:add('Hit Informer', {
    open = Windows.states.Settings,
    pos = Windows.positions.Settings,
    pivot = imgui.ImVec2(0.5, 0.5),
    size = imgui.ImVec2(SETTINGS_DESIGN.w, SETTINGS_DESIGN.h),
    flags = imgui.WindowFlags.NoResize + imgui.WindowFlags.NoCollapse + imgui.WindowFlags.NoTitleBar
        + imgui.WindowFlags.NoSavedSettings,
    borderSize = new.float(1),
    dragging = new.bool(true),
    titlebarHeight = new.int(30),
    overlay = new.bool(false),
    role = windowM.ROLE_WINDOW,
    allowCursor = new.bool(true),
    onClose = function() saveConfig() end,
    sizer = function(size)
        size.x = scaleM.i(SETTINGS_DESIGN.w)
        size.y = scaleM.i(SETTINGS_DESIGN.h)
        scaleM.clampToScreen(size, 0.92)
    end,
    draw = function()
        if not TABS then buildTabs() end
        styleM.card(CARD)
        styleM.tabBodies('##hiTabs', '##hiBody', TABS, bodySize)

        -- Footer outside every child, so it cannot be scrolled away from.
        imgui.Separator()
        if imgui.Button("Save") then
            saveConfig()
            notification.Notification(scriptName, "Settings saved.", "success", 5.0)
        end
        imgui.SameLine()
        if imgui.Button("Reset to defaults") then resetToDefaults() end
        imgui.SameLine()
        if imgui.Button("Close") then Windows.states.Settings[0] = false end
    end,
})

-- ---- the overlays ---------------------------------------------------------
--[[
    Auto-sized from their text, which can only be measured inside a frame
    (wanted.lua: measuring from a sizer at load crashed in cimguidx9.dll), so
    measureOverlays() runs from the OnFrame draw callback right before
    windows:render(). Widths are measured once per line and again only after a
    font bake, and the size eases toward the target so a feed that gains or
    loses a line does not snap.
]]
local FADE_TIME = 500   -- ms of fade at the end of a feed line's life

--[[
    THE TEMPLATES. While the settings window is open every enabled overlay is
    drawn where it will be, with a caption and an outline so it reads as
    something to drag: an empty feed fills with as many sample lines as the
    Lines setting shows, formatted exactly as a real line would be on this
    server (with or without who), and the statistics show their live numbers.
    The damage numbers and hitmarker have their own template, at the aiming
    crosshair (hitinformer.effects).
]]
local SAMPLE_WHO = {'Player_One', 'Player_Two', 'Player_Three', 'Player_Four'}
local SAMPLES = {
    dealt = {
        {46.2, 'Desert Eagle', 'head', 23}, {9.9, 'M4', 'torso', 41}, {33, 'Shotgun', 'left leg', 8},
        {46.2, 'Desert Eagle', 'torso', 19}, {8.3, 'MP5', 'right arm', 30}, {24.8, 'Country Rifle', 'torso', 88},
        {6.6, 'Micro SMG', 'groin', 12}, {41.3, 'Sniper Rifle', 'head', 140},
    },
    taken = {
        {9.9, 'M4', 'torso', 35}, {46.2, 'Desert Eagle', 'left arm', 17}, {8.3, 'MP5', 'right leg', 26},
        {26.4, 'Shotgun', 'torso', 6}, {9.9, 'AK-47', 'head', 52}, {6.6, 'Tec-9', 'left leg', 14},
        {41.3, 'Sniper Rifle', 'torso', 160}, {13.2, 'Silenced 9mm', 'groin', 21},
    },
}

local CAPTIONS = {
    dealt = {text = '{8A8F98}DAMAGE DEALT - drag to move', plain = 'DAMAGE DEALT - drag to move'},
    taken = {text = '{8A8F98}DAMAGE TAKEN - drag to move', plain = 'DAMAGE TAKEN - drag to move'},
    stats = {text = '{8A8F98}STATISTICS - drag to move', plain = 'STATISTICS - drag to move'},
}

local sampleCache = {dealt = {}, taken = {}}

--- The sample lines for a feed, rebuilt only when the line count or the
--- who-decision changes.
local function sampleLines(kind)
    local count, who = Overlays.Lines[0], showWho()
    local c = sampleCache[kind]
    if c.count == count and c.who == who then return c.lines end
    local lines = {}
    for i = 1, count do
        local row = SAMPLES[kind][i]
        local colored, plain = recordM.feedLine({
            kind = kind, damage = row[1], weaponName = row[2], bodyName = row[3], distance = row[4],
            playerId = 10 + i, name = SAMPLE_WHO[(i - 1) % #SAMPLE_WHO + 1],
        }, who)
        lines[i] = {text = colored, plain = plain}
    end
    c.count, c.who, c.lines = count, who, lines
    return lines
end

local function settingsOpen() return Windows.states.Settings[0] end

local overlayState = {
    dealt = {lines = nil, shown = {}},
    taken = {lines = nil, shown = {}},
    stats = {lines = nil, shown = {}},
}

--[[
    What an overlay draws this frame: its lines, and while the settings window
    is open a caption above them (and sample lines in an empty feed). Filled
    into a table the overlay keeps, so there is no per-frame allocation.
]]
local function withTemplate(key, lines)
    if not settingsOpen() then return lines end
    local shown = overlayState[key].shown
    for i = #shown, 1, -1 do shown[i] = nil end
    shown[1] = CAPTIONS[key]
    for i = 1, #lines do shown[i + 1] = lines[i] end
    return shown
end

local function feedLines(kind)
    local lines = recordM.lines(kind)
    if not lines[1] and settingsOpen() then lines = sampleLines(kind) end
    return withTemplate(kind, lines)
end

local statsEntries = {version = -1, list = {}}
local function statsLines()
    local texts = settingsM.statsLines()
    if statsEntries.version ~= combatM.stats().version then
        statsEntries.version = combatM.stats().version
        local list = {}
        for i, t in ipairs(texts) do list[i] = {text = t, plain = t} end
        statsEntries.list = list
    end
    return statsEntries.list
end

local function measure(name, lines)
    local e = windows:get(name)
    if not e then return end
    local maxW, totalH = 0, 0
    local lineH = imgui.GetTextLineHeight()
    local spacing = imgui.GetTextLineHeightWithSpacing() - lineH
    for i = 1, #lines do
        local line = lines[i]
        if line.gen ~= atlasGeneration then
            line.w = imgui.CalcTextSize(line.plain).x
            line.gen = atlasGeneration
        end
        if line.w > maxW then maxW = line.w end
        totalH = totalH + lineH + (i > 1 and spacing or 0)
    end
    local tw, th = maxW + overlayPadding.x * 2 + 2, totalH + overlayPadding.y * 2
    e.size.x = e.size.x + (tw - e.size.x) * 0.5
    e.size.y = e.size.y + (th - e.size.y) * 0.5
end

local function measureOverlays()
    if not (Overlays.Dealt[0] or Overlays.Taken[0] or Overlays.Stats[0]) then return end
    local k = scaleM.auto() * Overlays.Scale[0]
    overlayPadding.x, overlayPadding.y = math.floor(8 * k + 0.5), math.floor(6 * k + 0.5)
    local now = os.clock() * 1000
    local lifetime = Overlays.Duration[0] * 1000
    recordM.prune('dealt', lifetime, now)
    recordM.prune('taken', lifetime, now)

    local pushed = fontData.overlay.ptr ~= nil
    if pushed then imgui.PushFont(fontData.overlay.ptr) end
    overlayState.dealt.lines = feedLines('dealt')
    overlayState.taken.lines = feedLines('taken')
    overlayState.stats.lines = withTemplate('stats', statsLines())
    measure('Damage dealt', overlayState.dealt.lines)
    measure('Damage taken', overlayState.taken.lines)
    measure('Hit statistics', overlayState.stats.lines)
    if pushed then imgui.PopFont() end
end

local function drawLines(lines)
    local now = os.clock() * 1000
    local lifetime = Overlays.Duration[0] * 1000
    for i = 1, #lines do
        local line = lines[i]
        local alpha = 1.0
        if line.time then
            local left = lifetime - (now - line.time)
            if left < FADE_TIME then alpha = math.max(0, left / FADE_TIME) end
        end
        imgui.PushStyleVarFloat(imgui.StyleVar.Alpha, alpha)
        imgui_funcs.TextColoredRGB(line.text)
        imgui.PopStyleVar()
    end
end

-- The template outline, in the accent so it reads as this mod's.
local templateBorder = imgui.ImVec4(ACCENT[1], ACCENT[2], ACCENT[3], 0.85)
local templateBackground = imgui.ImVec4(0.03, 0.04, 0.06, 0.35)

local function overlayStyle(p)
    local open = settingsOpen()
    local bg = Overlays.ShowBackground[0] and Overlays.BackgroundColor
        or (open and templateBackground or noBackground)
    p:color(imgui.Col.WindowBg, bg)
    p:color(imgui.Col.Border, open and templateBorder or noBackground)
    p:varFloat(imgui.StyleVar.WindowBorderSize, open and 1 or 0)
    p:varFloat(imgui.StyleVar.WindowRounding, Overlays.Rounding[0])
    p:varVec2(imgui.StyleVar.WindowPadding, overlayPadding)
    -- ImGui's 32x32 default minimum would pad a one-line feed into a box.
    p:varVec2(imgui.StyleVar.WindowMinSize, overlayMinSize)
    -- Guarded: a failed atlas rebuild leaves the pointer nil, and PushFont(nil) faults.
    if fontData.overlay.ptr then p:font(fontData.overlay.ptr) end
end

local function addOverlay(name, key, stateKey, openFlag, pivot, visible)
    local st = overlayState[stateKey]
    windows:add(name, {
        open = openFlag,
        conditions = function() return allowed() and visible() and not isPauseMenuActive() end,
        pos = Windows.positions[key],
        pivot = pivot,
        size = imgui.ImVec2(0, 0),
        -- Movable only while the settings window is open, so a stray click in
        -- a fight cannot shove it across the screen. Closing ends a drag.
        dragging = settingsOpen,
        titlebarHeight = new.int(-1),
        overlay = new.bool(true),
        role = windowM.ROLE_OVERLAY,
        allowCursor = new.bool(false),
        style = overlayStyle,
        draw = function() if st.lines then drawLines(st.lines) end end,
    })
end

addOverlay('Damage dealt', 'Dealt', 'dealt', Overlays.Dealt, imgui.ImVec2(1, 0),
    function() return settingsOpen() or recordM.lines('dealt')[1] ~= nil end)
addOverlay('Damage taken', 'Taken', 'taken', Overlays.Taken, imgui.ImVec2(1, 0),
    function() return settingsOpen() or recordM.lines('taken')[1] ~= nil end)
addOverlay('Hit statistics', 'Stats', 'stats', Overlays.Stats, imgui.ImVec2(0, 1),
    function() return true end)

windows:buildSizes()
scaleM.onRebuild(function() windows:buildSizes() end)

-- THREE arguments: imgui.OnFrame(cond, beforeFrame, draw). The atlas rebuild
-- must be in the before-frame hook, outside the frame ImGui is building.
local mainFrame = imgui.OnFrame(function() return not terminating end,
function()
    if uiScaleDirty then
        uiScaleDirty = false
        commitUIScale()
    end
end,
function()
    -- Do NOT touch HideCursor / LockPlayer here: akacross.cursor owns them.
    mousePos.x, mousePos.y = getCursorPos()
    measureOverlays()
    notification.RenderNotifications()
    windows:render()
    notification.RenderModalNotifications()
end)

cursorM.setup{guards = {spawned = false}}
cursorM.attach(mainFrame)
windows:attachCursor(cursorM, scriptName)
windows:attachLayers(scriptName)
notification.AttachCursor(cursorM, scriptName)

-- ---------------------------------------------------------------------------
-- Native effects: damage numbers and hitmarkers
-- ---------------------------------------------------------------------------
--[[
    Handed to akacross.draw once and offered a present from onD3DPresent. The
    visible predicate is derived once per present, because draw backends may
    read it from a thread this script does not choose (see hud.lua). Submitted
    through the overlay host when one is running, so the numbers layer with
    every other mod's drawing.
]]
local effectsOn = false
drawM.central('hitinformer:effects', 110)
drawM.attach(effectsM.pass, function() return effectsOn end)

local presentFailed = false
function onD3DPresent()
    -- The number/marker template follows the settings window.
    effectsM.setPreview(Windows.states.Settings[0] and allowed())
    effectsOn = not terminating and effectsM.active() and allowed() and not isPauseMenuActive()
    if not effectsOn then return end
    local ok, err = pcall(drawM.present)
    if not ok and not presentFailed then
        presentFailed = true   -- once: this runs every frame
        L.error("effects pass failed: %s", tostring(err))
    end
end

-- ---------------------------------------------------------------------------
-- SA-MP events
-- ---------------------------------------------------------------------------
--[[
    Only our OWN traffic is read: the bullets we send and the damage the client
    reports for us. No incoming bullet sync handler exists, so nothing here
    ever sees where another player fired. None of these returns a value, so no
    packet is ever blocked or rewritten.
]]
local function recordHit(rec)
    local kind = rec.kind
    if (kind == 'dealt' and Overlays.Dealt[0]) or (kind == 'taken' and Overlays.Taken[0]) then
        recordM.feed(rec, Overlays.Lines[0], showWho())
    end
    if Settings.Log[0] then recordM.log(rec) end
end

function sampev.onSendBulletSync(data)
    if not allowed() then return end
    combatM.shot(data)
end

function sampev.onSendGiveDamage(playerId, damage, weapon, bodypart)
    if not allowed() or playerId == combatM.INVALID_PLAYER then return end
    local rec = combatM.dealt(playerId, damage, weapon, bodypart)
    effectsM.dealt(rec)
    recordHit(rec)
end

function sampev.onSendTakeDamage(playerId, damage, weapon, bodypart)
    -- 65535 is the environment: falls, explosions, drowning.
    if not allowed() or playerId == combatM.INVALID_PLAYER then return end
    local rec = combatM.taken(playerId, damage, weapon, bodypart)
    effectsM.taken(rec)
    recordHit(rec)
end

-- ---------------------------------------------------------------------------
-- Commands
-- ---------------------------------------------------------------------------
local function toggleMenu()
    Windows.states.Settings[0] = not Windows.states.Settings[0]
end

local function showStats()
    for _, line in ipairs(settingsM.statsLines()) do say(line, CLR_BLUE) end
end

local function showHelp()
    say(("v%s - damage numbers, hitmarkers, hit sounds and a hit feed."):format(scriptVersion), CLR_BLUE)
    say("{6BB6E8}/hinfo{FFFFFF} - open settings")
    say("{6BB6E8}/hinfo on{FFFFFF} | {6BB6E8}/hinfo off{FFFFFF} - master switch")
    say("{6BB6E8}/hinfo stats{FFFFFF} - this session's accuracy and damage")
    say("{6BB6E8}/hinfo reset{FFFFFF} - start the statistics from zero")
    say("{6BB6E8}/hinfo log{FFFFFF} [level|area] - what this mod reports in chat")
end

local function dispatch(params)
    local sub, rest = tostring(params or ''):match('^%s*(%S*)%s*(.-)%s*$')
    sub = (sub or ''):lower()
    if sub == '' then toggleMenu() return end
    if sub == 'on' or sub == 'off' then
        local want = sub == 'on'
        if Settings.Enable[0] == want then
            say(("Already %s."):format(sub), CLR_YELLOW)
            return
        end
        setEnabled(want)
        say(("{%06x}%s"):format(want and CLR_GREEN or CLR_RED, sub))
        return
    end
    if sub == 'stats' then showStats() return end
    if sub == 'reset' then
        combatM.resetStats()
        say("Statistics reset.", CLR_GREEN)
        return
    end
    -- `/hinfo log [level|area]`: what reaches chat (akacross.log, the family's
    -- log subcommand). The damage log itself is the Log tab.
    if sub == 'log' then
        if not L.reply then say("Logging needs lib/akacross/log.lua.", CLR_YELLOW) return end
        L.reply(rest, "/hinfo log", function(line) say(line) end)
        return
    end
    if sub == 'help' then showHelp() return end
    say(("Unknown option '%s'."):format(sub), CLR_RED)
    showHelp()
end

-- ---------------------------------------------------------------------------
-- Lifecycle
-- ---------------------------------------------------------------------------
local FLUSH_EVERY = 2.0   -- seconds between damage-log writes

local function flushLog()
    local n, err = recordM.flush()
    if n == nil then L.warn("damage log not written: %s", tostring(err)) end
end

function main()
    rescan()
    if not isSampLoaded() then return end
    while not isSampAvailable() do wait(100) end

    sampRegisterChatCommand("hinfo", dispatch)
    log("ready - /hinfo, /hinfo help")

    -- Nothing here is per frame (the drawing is in the present and the
    -- OnFrame), so the loop only has to be as fine as its slowest timer.
    local lastFlush = os.clock()
    while true do
        wait(100)
        serversM.tick()
        local now = os.clock()
        if cfgDirtyAt and now - cfgDirtyAt > SAVE_DELAY then saveConfig() end
        if now - lastFlush > FLUSH_EVERY then
            lastFlush = now
            flushLog()
        end
    end
end

function onWindowMessage(msg, wparam, lparam)
    -- Escape closes the focused menu instead of opening the game's pause screen.
    if windowM.escapeKey(msg, wparam, lparam) then return end
end

function onScriptTerminate(scr, quitGame)
    if scr ~= thisScriptRef then return end
    -- Close the exit gate first: everything below can fault, and nothing may
    -- still be drawing while it does.
    terminating = true
    effectsOn = false
    pcall(flushLog)
    pcall(saveConfig)
    pcall(effectsM.shutdown)
end
