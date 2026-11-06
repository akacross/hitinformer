-- SPDX-License-Identifier: GPL-3.0-or-later
script_name("hitinformer")
script_description("Damage numbers, hitmarkers, hit sounds, a hit feed and accuracy stats - kept off on roleplay servers.")
script_version("2.1.1")
script_authors("akacross")
script_url("https://gitlab.com/akacross/hitinformer")

-- Profiler first (akacross.perf): it has to see every wait() and event handler
-- this script registers. Inert until /perf turns it on for every mod at once.
do local ok, perf = pcall(require, 'akacross.perf'); if ok then perf.setup{env = getfenv(1)} end end

--[[
    hitinformer - what your shots did, for deathmatch: damage numbers, a
    hitmarker, hit sounds, dealt/taken feeds, session statistics and a damage
    log. On the servers in hitinformer.servers' LIST the feed never says who.
    No bullet tracers, and the damage log never names a player.

    Based on Musaigen's "Absolute Damage Informer" 1.0.3 (2019): the idea and
    the feature set are his; none of its code, sounds or images are used.
    Copyright (C) 2026 akacross. GPL-3.0, see LICENSE. See docs/HITINFORMER.md.

      hitinformer.lua            config, windows, events, commands, lifecycle
      lib/hitinformer/combat     what just happened (records, pairing, stats)
      lib/hitinformer/effects    what you see and hear on a hit (native pass)
      lib/hitinformer/record     what is kept (the feeds, the damage log)
      lib/hitinformer/servers    where the feed stays anonymous
      lib/hitinformer/settings   the settings tabs
]]

local thisScriptRef = thisScript()
local scriptName    = thisScriptRef.name
local scriptVersion = tostring(thisScriptRef.version or '')
local shortName     = "hinfo"
local MOD_ID        = 'hitinformer'
local REPO_URL      = 'https://gitlab.com/akacross/hitinformer'
local RELEASE_REF   = 'v' .. scriptVersion

-- Exit gate: set in onScriptTerminate so the OnFrame and the native pass stop
-- before the D3D teardown (docs/CRASH_ANALYSIS.md step 0).
local terminating = false

-- ---------------------------------------------------------------------------
-- Dependencies
-- ---------------------------------------------------------------------------
-- One tier, all required: the settings window is the only way to configure
-- this mod, so a missing file is named and the mod stays down.
local DEPENDENCIES = {
    {name = 'moonloader',             var = 'moonloader'},
    {name = 'ffi',                    var = 'ffi'},
    {name = 'samp.events',            var = 'sampev'},
    {name = 'game.weapons',           var = 'weapons'},
    {name = 'akacross.config',        var = 'configM'},
    {name = 'akacross.chat',          var = 'chatM'},
    {name = 'akacross.rp',            var = 'rpM'},        -- the server name (servers.lua reads it)
    {name = 'akacross.log',           var = 'logM'},
    {name = 'akacross.commands',      var = 'cmdM'},   -- chat commands, handed back on terminate
    {name = 'akacross.mimgui',        var = 'imgui'},
    {name = 'akacross.scale',         var = 'scaleM'},
    {name = 'akacross.window',        var = 'windowM'},
    {name = 'akacross.app',           var = 'appM'},
    {name = 'akacross.updater',       var = 'updaterM'},   -- the release flow (UI-free)
    {name = 'akacross.update_ui',     var = 'updateUiM'},   -- its banner, section and window
    {name = 'akacross.hotkeys',       var = 'hotkeysM'},   -- the bind set (editor: akacross.keybinds)
    {name = 'akacross.cursor',        var = 'cursorM'},
    {name = 'akacross.notifications', var = 'notification'},
    {name = 'akacross.style',         var = 'styleM'},
    {name = 'akacross.ui',            var = 'uiM'},
    {name = 'akacross.interface',     var = 'interfaceM'},
    {name = 'akacross.imgui_funcs',   var = 'imgui_funcs'},
    {name = 'akacross.font_atlas',    var = 'fontAtlasM'},
    {name = 'akacross.draw',          var = 'drawM'},
    -- the ImGui backend akacross.draw can switch to (Damage tab > Drawing)
    {name = 'akacross.draw_imgui',    var = 'drawImguiM', required = false},
    -- checkChatDialogScoreboardConsolePause, published by install_globals() below
    {name = 'akacross.functions',     var = 'extra_funcs'},
    {name = 'hitinformer.combat',     var = 'combatM'},
    {name = 'hitinformer.effects',    var = 'effectsM'},
    {name = 'hitinformer.record',     var = 'recordM'},
    {name = 'hitinformer.servers',    var = 'serversM'},
    {name = 'hitinformer.settings',   var = 'settingsM'},
}

-- Assets under resource/ (BOOT-5), synced by hash at startup
-- (deps.syncAssets). The fonts are autobind's bytes and paths. Sounds and
-- markers a player adds are theirs and never listed.
local ASSETS = {
    {path = 'hitmarkers/cross.png', url = 'https://gitlab.com/akacross/hitinformer/-/raw/main/resource/hitmarkers/cross.png'},
    {path = 'audio/hitsounds/thud.wav', url = 'https://gitlab.com/akacross/hitinformer/-/raw/main/resource/audio/hitsounds/thud.wav'},
    {path = 'audio/hitsounds/tick.wav', url = 'https://gitlab.com/akacross/hitinformer/-/raw/main/resource/audio/hitsounds/tick.wav'},
    {path = 'fonts/fa-solid-900.ttf', url = 'https://gitlab.com/akacross/autobind/-/raw/main/resource/fonts/fa-solid-900.ttf'},
    {path = 'fonts/SamsungSans-Medium.ttf', url = 'https://gitlab.com/akacross/autobind/-/raw/main/resource/fonts/SamsungSans-Medium.ttf'},
}

-- ---------------------------------------------------------------------------
-- Bootstrap (BOOT-2/3): the same bytes in every mod - only the identity locals
-- (MOD_ID, REPO_URL, RELEASE_REF) and DEPENDENCIES above it differ. All it can
-- leave to the shared runtime is deps.boot (sync this release's manifest,
-- repair, load); what stays here fetches lib/akacross/deps.lua itself when it
-- is missing or too old to boot. Natives only: it repairs what it would import.
-- lib/akacross/test/entry_check.lua fails any entry whose copy has drifted.
-- ---------------------------------------------------------------------------
local function bootstrapDeps()
    if type(lua_thread) ~= 'table' or type(downloadUrlToFile) ~= 'function' then return false end
    local wd = getWorkingDirectory()
    local path = wd .. '\\lib\\akacross\\deps.lua'
    local f = io.open(path, 'rb')
    local text = f and f:read('*a') or ''
    if f then f:close() end
    if text:find('function deps.boot', 1, true) then return false end

    -- this release's manifest, for THIS version only: it names deps.lua's URL
    -- (the shared runtime's tag the release was built with)
    local function manifestAt(file)
        local h = io.open(file, 'rb')
        local chunk = h and loadstring(h:read('*a') or '')
        if h then h:close() end
        if not chunk then return nil end
        local ok, m = pcall(setfenv(chunk, {}))
        return ok and type(m) == 'table' and m.version == scriptVersion and type(m.files) == 'table' and m or nil
    end
    -- download, prove it, install, reload
    local function fetch(url, target, proven)
        local staging = target .. '.new'
        createDirectory(target:match('^(.*)\\'))
        os.remove(staging)
        downloadUrlToFile(url, staging, function(_, status)
            if status ~= 6 then return end
            lua_thread.create(function()
                wait(750)   -- status 6 fires before the handle closes
                if not proven(staging) then os.remove(staging) return end
                os.remove(target)
                if not os.rename(staging, target) then
                    -- Wine/Windows: rename fails while any handle is open
                    local src = io.open(staging, 'rb')
                    local dst = src and io.open(target, 'wb')
                    if dst then dst:write(src:read('*a')); dst:close() end
                    if src then src:close() end
                    os.remove(staging)
                end
                thisScriptRef:reload()
            end)
        end)
    end

    local say = '[' .. shortName:upper() .. '] lib/akacross/deps.lua is ' .. (#text > 0 and 'too old' or 'missing')
    local manifestPath = wd .. '\\lib\\' .. MOD_ID .. '\\manifest.lua'
    local m = manifestAt(manifestPath)
    if not m then
        print(say .. " - fetching this release's manifest to find it")
        fetch(REPO_URL .. '/-/raw/' .. RELEASE_REF .. '/lib/' .. MOD_ID .. '/manifest.lua', manifestPath, manifestAt)
        return true
    end
    local spec = m.files['akacross/deps.lua']
    local url = type(spec) == 'table' and type(spec.url) == 'string' and spec.url:find('^https://') and spec.url
    if not url then return false end
    if #text > 0 then
        -- an old copy is replaced at most once per version: a tag still
        -- serving it must not be refetched every launch
        local marker = wd .. '\\config\\' .. MOD_ID .. '\\.depsboot'
        local mf = io.open(marker, 'rb')
        local seen = mf and mf:read('*a')
        if mf then mf:close() end
        if seen == scriptVersion then return false end
        createDirectory(wd .. '\\config\\' .. MOD_ID)
        mf = io.open(marker, 'wb')
        if mf then mf:write(scriptVersion); mf:close() end
    end
    print(say .. ' - fetching it, then repairing the rest')
    fetch(url, path, function(file) return loadfile(file) ~= nil end)
    return true
end
if bootstrapDeps() then
    function main() wait(-1) end
    return
end

-- deps.boot: sync against this release's manifest (fetched once when absent),
-- repair what is missing, then load DEPENDENCIES in order. `repairing` means a
-- download is under way and the script reloads when it lands, so this
-- instance parks; a failed load has printed what is missing and installed a
-- main() that repeats it in chat - a module cannot end the chunk that called it.
local okDeps, deps = pcall(require, 'akacross.deps')
if not (okDeps and type(deps) == 'table' and deps.boot) then
    print('[' .. shortName:upper() .. '] cannot start - lib/akacross/deps.lua is unavailable')
    return
end
local modules, depReport, repairing = deps.boot{
    mod = MOD_ID, repo = REPO_URL, ref = RELEASE_REF, version = scriptVersion,
    label = shortName:upper(), script = thisScriptRef, dependencies = DEPENDENCIES,
}
if repairing then
    function main() wait(-1) end
    return
end
if not depReport.ok then return end

local sampev       = modules.sampev
local configM      = modules.configM
local chatM        = modules.chatM
local imgui        = modules.imgui
local scaleM       = modules.scaleM
local windowM      = modules.windowM
local appM         = modules.appM
local updaterM   = modules.updaterM
local updateUiM  = modules.updateUiM
local hotkeysM     = modules.hotkeysM
local cursorM      = modules.cursorM
local notification = modules.notification
local styleM       = modules.styleM
local uiM          = modules.uiM
local interfaceM   = modules.interfaceM
local imgui_funcs  = modules.imgui_funcs
local fontAtlasM   = modules.fontAtlasM
local drawM        = modules.drawM
-- loading it registers akacross.draw's 'imgui' backend; nil when it failed
local drawImguiM   = modules.drawImguiM
local combatM      = modules.combatM
local effectsM     = modules.effectsM
local recordM      = modules.recordM
local serversM     = modules.serversM
local rpM          = modules.rpM
local settingsM    = modules.settingsM

local extra_funcs  = modules.extra_funcs
extra_funcs.install_globals()

local new = imgui.new

-- ---------------------------------------------------------------------------
-- Chat and log
-- ---------------------------------------------------------------------------
local C = chatM.colors
local CLR_GREEN, CLR_YELLOW, CLR_RED, CLR_BLUE = C.green, C.yellow, C.red, C.blue
local say = chatM.helpers(scriptName, shortName)
-- errors and warnings to moonloader.log, info and above to logs\akacross.log
local logM = modules.logM
local cmdM = modules.cmdM
local log = logM.setup{name = scriptName}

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
-- Globals read at call time by lib/hitinformer/settings. File names are plain
-- strings (Damage.Font, MarkerFile, DealtFile ...), not folder-listing indexes.
Settings = {
    Enable  = new.bool(true),       -- the master switch (the card toggles it)
    Log     = new.bool(true),       -- the damage log: Log tab and the daily file
    uiScale = new.float[1](1.0),
}

Damage = {
    Numbers    = new.bool(true),
    Stack      = new.bool(true),        -- hits on one player add up in one number and one marker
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
    -- what draws the numbers and markers: 'native' (the game renderer) or 'imgui'
    Renderer   = 'native',
}

Sounds = {
    Dealt       = new.bool(true),
    DealtFile   = 'tick.wav',
    DealtVolume = new.float[1](1.0),
    Taken       = new.bool(true),
    TakenFile   = 'thud.wav',
    TakenVolume = new.float[1](1.0),
}

-- The feeds and the statistics are ImGui overlays in the window registry.
-- Their scale rides the resolution factor, never the UI-scale slider.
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
    -- feeds redraw at the monitor's refresh rate instead of 30 Hz; the
    -- statistics stay at 30 (nothing on them moves)
    MatchRefresh    = new.bool(false),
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
        -- not persisted open; one command away
        Settings = new.bool(false),
    },
}

-- The binds: the Menu key only, which the bind set adds (unbound). The set is
-- made before the load, so it holds the shipped chords (akacross.hotkeys).
local Keybinds = {}
local bindSet = hotkeysM.set{binds = Keybinds, menu = Windows.states.Settings, log = log}

-- register() must see the defaults: cjc snapshots them for reset on first load.
-- The ranges are what the menu can set: an out-of-range value is clamped on
-- load, a wrong type goes back to its default.
-- The release (akacross.updater): check, offer, /hinfo update, the update
-- window and notice. State in config/hitinformer/update.json.

local release = updaterM.release{
    label = 'Hitinformer', mod = MOD_ID, repo = REPO_URL, version = scriptVersion,
    scriptPath = thisScriptRef.path, command = '/hinfo', log = log,
    say = function(t) say(t) end,
    toast = function(text, kind) notification.Notification(scriptName, text, kind or 'info', 8.0) end,
    reload = function() thisScriptRef:reload() end,
}

local cfg = configM.open('hitinformer')
    :register('settings', Settings, {schema = {version = 1, ranges = {uiScale = {0.5, 2.0}}}})
    :register('damage', Damage, {schema = {version = 1,
        ranges = {FontSize = {8, 40}, MarkerSize = {8, 64}, Placement = {0, 1}, Motion = {0, 1}},
        conform = function(t)
            if t.Font == '' then t.Font = 'Arial' end
            if t.Renderer ~= 'imgui' then t.Renderer = 'native' end
        end}})
    :register('sounds', Sounds, {schema = {version = 1, ranges = {DealtVolume = {0, 1}, TakenVolume = {0, 1}}}})
    :register('overlays', Overlays, {schema = {version = 1,
        ranges = {Lines = {1, recordM.MAX_FEED}, Duration = {1, 10}, Scale = {0.4, 3.0}, Rounding = {0, 12}}}})
    :register('windows', Windows, {schema = {version = 1}})
    :register('keybinds', Keybinds, {clear = hotkeysM.clearSaved, schema = {version = 1}})
release:register(cfg)   -- config/hitinformer/update.json
cfg:load()
cfg:autosave{quiet = 2000}
-- a file in which every bind is empty gets the shipped chords back
bindSet:repair(cfg, 'keybinds')
Windows.states.Settings[0] = false

-- Saved two quiet seconds after the last change (cfg:autosave); a change the
-- script knows about makes the next poll look at once.
local function saveConfig() cfg:save() end
local function markDirty() cfg:touch() end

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
            findClose(handle)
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

local soundsReady = false   -- the audio streams can be loaded (SA-MP is up)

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
    if soundsReady then effectsM.preloadSounds() end
end

-- ---------------------------------------------------------------------------
-- The gate
-- ---------------------------------------------------------------------------
--- Everything this mod does is behind the master switch.
local function allowed()
    return Settings.Enable[0]
end

-- A feed line may say who only with the player's toggle on and off a listed
-- server. serversM.restricted() is true until the server name is known.
local function showWho()
    return Overlays.Names[0] and not serversM.restricted()
end

-- fastmap's overlay guard: up with chat or a dialog open, hidden behind the
-- scoreboard and the pause menu, with the chat display off and while F10 is down.
local function overlaysAllowed()
    return isSampAvailable()
        and checkChatDialogScoreboardConsolePause(false, false, true, false, true)
        and sampGetChatDisplayMode() > 0
        and not isKeyDown(VK_F10)
end

local function clearScreen()
    effectsM.clear()
    recordM.clearFeeds()
end

-- ---------------------------------------------------------------------------
-- Modules
-- ---------------------------------------------------------------------------
recordM.setup{dir = LOG_DIR}

-- Server detection is akacross.rp's: rpM.tick() in main() reads the name.
rpM.setup{script = scriptName, claims = false, log = log.scope('rp').line}

serversM.setup{
    serverName = rpM.serverName,
    onChange = function(listed, entry, name)
        if listed then
            -- lines already on screen may carry names from the last server
            recordM.clearFeeds()
            log.info(("server %q matches %q - names and ids stay out of the feed"):format(name or '?', entry or '?'))
        else
            log.info(("server %q is not a listed roleplay server"):format(name or '?'))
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

-- The renderer the Damage tab asked for, applied on the next present (the
-- font and hitmarker belong to the backend that made them). The saved one is
-- applied on the first present, before anything is made.
local pendingRenderer = Damage.Renderer

local function applyRenderer(name)
    if not drawM.available(name) then name = 'native' end
    Damage.Renderer = name
    if drawM.backend() == name then return end
    effectsM.releaseResources()
    drawM.use(name)
end

settingsM.setup{
    renderer = {
        available = function() return drawM.available('imgui') end,
        get = function() return pendingRenderer or Damage.Renderer end,
        set = function(name) pendingRenderer = name; markDirty() end,
    },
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
-- The accent pair: a warm red (this mod is about being hit). The dim half is
-- the bright one x 0.52 per channel, autobind's rule.
local ACCENT     = {0xE8 / 255, 0x5D / 255, 0x4F / 255}   -- #E85D4F
local ACCENT_DIM = {0x79 / 255, 0x30 / 255, 0x29 / 255}   -- #793029

local UI_FONT_PX = 14.0

-- Two faces from one file: `menu` follows the UI-scale slider, `overlay`
-- follows the resolution factor times Overlays.Scale. Order matters: ImGui
-- draws with Fonts[0], which must be the menu.
local function overlayFontPx()
    return math.max(8, UI_FONT_PX * scaleM.auto() * Overlays.Scale[0])
end

-- Bumped on every atlas bake: the overlay's measured lines are cached against it.
local atlasGeneration = 0

-- The UI half every mod shares (akacross.app); `menu` is Fonts[0].
local app = appM.new{
    imgui = imgui, scale = scaleM, style = styleM, window = windowM, cursor = cursorM,
    notification = notification, fontAtlas = fontAtlasM, icons = uiM, imguiF = imgui_funcs,
    name = scriptName, label = shortName:upper(), log = log,
    alive = function() return not terminating end,
    accent = ACCENT, accentDim = ACCENT_DIM, uiScale = Settings.uiScale,
    screenRes = screenRes,
    fonts = {faces = {
        {name = 'menu', icons = true},
        {name = 'overlay', size = overlayFontPx, icons = true},
    }},
    onInit = function() atlasGeneration = atlasGeneration + 1 end,
    onScale = function() atlasGeneration = atlasGeneration + 1 end,
}
local windows = app.windows
local fontData = app.fonts

-- ---------------------------------------------------------------------------
-- Windows
-- ---------------------------------------------------------------------------
local noBackground = imgui.ImVec4(0, 0, 0, 0)
local overlayMinSize = imgui.ImVec2(0, 0)
local overlayPadding = imgui.ImVec2(8, 6)

-- ---- the status card ------------------------------------------------------
-- Status: the master switch, a listed roleplay server, not connected yet.
-- Strings are cached on the value that decides them (style.card calls these
-- every frame).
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
-- The Feed tab is the tallest; 600 fits it at 1.00x (measured in moondev).
local SETTINGS_DESIGN = {w = 660, h = 600}
local bodySize = styleM.tabBodySize

local INTERFACE_OPTS = {
    uiScale = Settings.uiScale,
    onApply = function() markDirty(); app:requestScale() end,
    overlays = {
        {label = 'Overlay text', id = 'hiOverlayScale', cdata = Overlays.Scale, min = 0.5, max = 2.5,
         tooltip = 'Size of the hit feed and statistics text, on top of the automatic resolution scaling.',
         onCommit = function() markDirty(); app:requestScale() end},
    },
    factors = {
        {label = 'Menus', value = scaleM.get},
        {label = 'Overlays', value = function() return scaleM.auto() * Overlays.Scale[0] end},
    },
    notes = {
        'Apply rebuilds the font atlas once at the selected size.',
        'Damage numbers use their own font, set on the Damage tab.',
    },
    -- the Menu key's editor row, under the scale
    extras = function() bindSet:render() end,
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
            updateUiM.section(release)
        end,
    }
    TABS[#TABS + 1] = settingsM.aboutTab()
end

-- Points the registry back at the config's cdata after a reset: cjc's fallback
-- path replaces the object, and a window holding the old one goes detached.
local function rebindWindowConfig()
    -- The overlays keep their own always-true `open` (their switch is read
    -- by key in conditions); only their positions are rebound.
    local map = {
        ['Hit Informer'] = {'Settings', Windows.states.Settings},
        ['Damage dealt'] = {'Dealt'},
        ['Damage taken'] = {'Taken'},
        ['Hit statistics'] = {'Stats'},
    }
    for name, v in pairs(map) do
        local e = windows:get(name)
        if e then
            e.pos = Windows.positions[v[1]]
            if v[2] then e.open = v[2] end
        end
    end
end

local function resetToDefaults()
    local keptX, keptY = Windows.positions.Settings.x, Windows.positions.Settings.y
    cfg:reset()
    bindSet:reset()   -- cjc cannot reset binds; the set restores its own
    interfaceM.resync(Settings.uiScale)
    rebindWindowConfig()
    Windows.positions.Settings.x, Windows.positions.Settings.y = keptX, keptY
    Windows.states.Settings[0] = true
    rescan()
    effectsM.fontChanged()
    pendingRenderer = Damage.Renderer
    app:requestScale()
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
    sizer = function(size)
        size.x = scaleM.i(SETTINGS_DESIGN.w)
        size.y = scaleM.i(SETTINGS_DESIGN.h)
        scaleM.clampToScreen(size, 0.92)
    end,
    draw = function()
        if not TABS then buildTabs() end
        styleM.card(CARD)
        updateUiM.banner(release)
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
-- Auto-sized from their text, measurable only inside a frame (measuring from a
-- sizer at load crashed in cimguidx9.dll), so measureOverlays() runs from the
-- OnFrame callback before windows:render(). Widths are cached per line until a
-- font bake; the size eases toward the target.
local FADE_TIME = 500   -- ms of fade at the end of a feed line's life

-- Templates: while the settings window is open or the layout is edited, every
-- overlay draws where it will be, even switched off, with a caption and an
-- outline; an empty feed fills with sample lines formatted as on this server.
-- The damage numbers and hitmarker have their own (hitinformer.effects).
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

local CAPTION_NAMES = {dealt = 'DAMAGE DEALT', taken = 'DAMAGE TAKEN', stats = 'STATISTICS'}
-- The Overlays switch behind each overlay (also its Windows.positions key).
local OVERLAY_FLAG = {dealt = 'Dealt', taken = 'Taken', stats = 'Stats'}
local captionCache = {}

--- The caption line for an overlay's template. Kept per state, so a line's
--- measured width (cached on the table) survives from frame to frame.
local function caption(key, off, editing)
    local id = key .. (off and '+off' or '') .. (editing and '+edit' or '')
    local c = captionCache[id]
    if not c then
        local plain = CAPTION_NAMES[key] .. (off and ' (off)' or '') .. (editing and ' - drag to move' or '')
        c = {text = '{8A8F98}' .. plain, plain = plain}
        captionCache[id] = c
    end
    return c
end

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

-- preview while the settings window is open or the layout is edited
local function settingsOpen() return Windows.states.Settings[0] or windowM.editing() end

local overlayState = {
    dealt = {lines = nil, shown = {}},
    taken = {lines = nil, shown = {}},
    stats = {lines = nil, shown = {}},
}

-- What an overlay draws this frame: its lines, plus the caption and sample
-- lines while placing. Filled into a kept table (no per-frame allocation).
local function withTemplate(key, lines)
    if not settingsOpen() then return lines end
    local shown = overlayState[key].shown
    for i = #shown, 1, -1 do shown[i] = nil end
    shown[1] = caption(key, not (allowed() and Overlays[OVERLAY_FLAG[key]][0]), windowM.editing())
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
    if not (Overlays.Dealt[0] or Overlays.Taken[0] or Overlays.Stats[0] or settingsOpen()) then return end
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

local function addOverlay(name, key, stateKey, pivot, visible, refresh)
    local st = overlayState[stateKey]
    windows:add(name, {
        -- feeds fade at 30 Hz (or the monitor's rate, feedHz); the overlay
        -- host holds the frame in between
        refresh = refresh or 30,
        -- always open: the Overlays switch is read by key in conditions (a
        -- reset may replace the cdata), so a switched-off overlay can be placed
        open = new.bool(true),
        conditions = function()
            if not overlaysAllowed() then return false end
            return settingsOpen() or (allowed() and Overlays[key][0] and visible())
        end,
        pos = Windows.positions[key],
        pivot = pivot,
        size = imgui.ImVec2(0, 0),
        -- moved and resized only while the layout is edited, so a stray click
        -- in a fight can't shove it; the wheel sets the shared text scale
        movable = true, label = name,
        resize = {get = function() return Overlays.Scale end, min = 0.5, max = 2.5,
            onCommit = function() markDirty(); app:requestScale() end},
        titlebarHeight = new.int(-1),
        overlay = new.bool(true),
        role = windowM.ROLE_OVERLAY,
        allowCursor = new.bool(false),
        style = overlayStyle,
        draw = function() if st.lines then drawLines(st.lines) end end,
    })
end

-- The feeds' rate: 30 Hz, or the monitor's with Overlays.MatchRefresh on.
local function feedHz() return Overlays.MatchRefresh[0] and windowM.displayHz() or 30 end
addOverlay('Damage dealt', 'Dealt', 'dealt', imgui.ImVec2(1, 0),
    function() return recordM.lines('dealt')[1] ~= nil end, feedHz)
addOverlay('Damage taken', 'Taken', 'taken', imgui.ImVec2(1, 0),
    function() return recordM.lines('taken')[1] ~= nil end, feedHz)
addOverlay('Hit statistics', 'Stats', 'stats', imgui.ImVec2(0, 1),
    function() return true end)

updateUiM.attach(release, app)
app:start{prepare = function() measureOverlays() end}

-- ---------------------------------------------------------------------------
-- Native effects: damage numbers and hitmarkers
-- ---------------------------------------------------------------------------
-- Handed to akacross.draw once, offered a present from onD3DPresent. The
-- visible predicate is derived once per present (backends may read it from
-- another thread); submitted through the overlay host when one runs.
local effectsOn = false
drawM.central('hitinformer:effects', 110)
drawM.attach(effectsM.pass, function() return effectsOn end)

local presentFailed = false
function onD3DPresent()
    if pendingRenderer and not terminating then
        local name = pendingRenderer
        pendingRenderer = nil
        local ok, err = pcall(applyRenderer, name)
        if not ok then log.error("renderer switch failed: %s", tostring(err)) end
    end
    -- The number/marker template follows the settings window.
    effectsM.setPreview(Windows.states.Settings[0] and allowed())
    -- cold: the pass draws the font and hitmarker once, unseen, before a hit
    effectsOn = not terminating and allowed() and overlaysAllowed()
        and (effectsM.active() or effectsM.cold())
    if not effectsOn then return end
    local ok, err = pcall(drawM.present)
    if not ok and not presentFailed then
        presentFailed = true   -- once: this runs every frame
        log.error("effects pass failed: %s", tostring(err))
    end
end

-- ---------------------------------------------------------------------------
-- SA-MP events
-- ---------------------------------------------------------------------------
-- Only our own traffic is read: the bullets we send and the damage the client
-- reports for us. Nothing returns a value, so no packet is blocked or rewritten.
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
    params = params or ''
    -- `/hinfo log [level|area]`: what reaches chat; the damage log is the Log tab
    local logArgs = params:match('^%s*[Ll][Oo][Gg]%f[%A]%s*(.-)%s*$')
    if logArgs then log.reply(logArgs, '/hinfo log') return end
    if release:command(params) then return end   -- /hinfo update
    local sub, rest = tostring(params):match('^%s*(%S*)%s*(.-)%s*$')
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
    if n == nil then log.warn("damage log not written: %s", tostring(err)) end
end

function main()
    rescan()
    if not isSampLoaded() then return end
    -- the SA-MP API is SAMPFUNCS' (and it needs CLEO for its opcodes)
    if not isSampfuncsLoaded() then log.error('SAMPFUNCS (with CLEO) is required - not starting') return end
    while not isSampAvailable() do wait(100) end
    soundsReady = true
    effectsM.preloadSounds()   -- not on the first hit
    settingsM.preload()        -- not on the menu's first open
    release:start()   -- the post-update notice, then the startup check when turned on
    -- ASSETS by hash; a working copy (no manifest) has nothing to sync
    if okDeps and deps.syncAssets then
        deps.syncAssets({mod = MOD_ID, log = log.scope('assets').line}, function(ok, message, count)
            if not ok then log.warn("asset sync failed: %s", tostring(message)) end
            if (count or 0) > 0 then rescan() end
        end)
    end

    cmdM.register("hinfo", dispatch)
    log.info("ready - /hinfo, /hinfo help, /hinfo log")
    -- a config file the schema had to reset was backed up first; say where
    for _, note in ipairs(cfg:notes()) do say(note, CLR_YELLOW) end

    -- every frame for the bind poll (a press lasts one frame); the rest at 100 ms
    local lastFlush, nextTick = os.clock(), 0
    while true do
        wait(0)
        bindSet:poll()
        local now = os.clock()
        if now >= nextTick then
            nextTick = now + 0.1
            rpM.tick()
            serversM.tick()
            cfg:poll(getGameTimer())
        end
        if now - lastFlush > FLUSH_EVERY then
            lastFlush = now
            flushLog()
        end
    end
end

function onWindowMessage(msg, wparam, lparam)
    -- an armed rebind takes the key first (Escape cancels the rebind)
    if bindSet:message(msg, wparam) then return end
    -- Escape closes the focused menu instead of opening the game's pause screen.
    if windowM.escapeKey(msg, wparam, lparam) then return end
end

function onScriptTerminate(scr, quitGame)
    if scr ~= thisScriptRef then return end
    -- close the exit gate first: everything below can fault
    terminating = true
    pcall(cmdM.release, quitGame)   -- our chat commands; none while the game quits
    effectsOn = false
    pcall(flushLog)
    pcall(function() cfg:flush() end)   -- file I/O, safe on quit too
    pcall(effectsM.shutdown)
end
