-- SPDX-License-Identifier: GPL-3.0-or-later
script_name("hitinformer")
script_description("Damage numbers, hitmarkers, hit sounds, a hit feed and accuracy stats - kept off on roleplay servers.")
script_version("2.0.3")
script_authors("akacross")
script_url("https://gitlab.com/akacross/hitinformer")

-- Profiler first (akacross.perf): it has to see every wait() and event handler
-- this script registers. Inert until /perf turns it on for every mod at once.
do local ok, perf = pcall(require, 'akacross.perf'); if ok then perf.setup{env = getfenv(1)} end end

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

    The shared entry shape (DEPENDENCIES, then the bootstrap block every mod
    carries: self-heal pinned to this release's tag and the release manifest),
    with the UI stack of driving and wanted: akacross.window for the menu and the overlays,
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
local shortName     = "hinfo"
local MOD_ID        = 'hitinformer'
local REPO_URL      = 'https://gitlab.com/akacross/hitinformer'
local RELEASE_REF   = 'v' .. scriptVersion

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
    {name = 'hitinformer.combat',     var = 'combatM'},
    {name = 'hitinformer.effects',    var = 'effectsM'},
    {name = 'hitinformer.record',     var = 'recordM'},
    {name = 'hitinformer.servers',    var = 'serversM'},
    {name = 'hitinformer.settings',   var = 'settingsM'},
}

--[[
    ASSETS (BOOT-5): what this release draws and plays with, under resource/.
    Synced by hash at startup (deps.syncAssets), so a missing or republished
    file is fetched - they used to arrive only with the zip. The two fonts are
    the same bytes, under the same paths, as autobind's. Sounds and markers a
    player adds are theirs and never listed.
]]
local ASSETS = {
    {path = 'hitmarkers/cross.png', url = 'https://gitlab.com/akacross/hitinformer/-/raw/main/resource/hitmarkers/cross.png'},
    {path = 'audio/hitsounds/thud.wav', url = 'https://gitlab.com/akacross/hitinformer/-/raw/main/resource/audio/hitsounds/thud.wav'},
    {path = 'audio/hitsounds/tick.wav', url = 'https://gitlab.com/akacross/hitinformer/-/raw/main/resource/audio/hitsounds/tick.wav'},
    {path = 'fonts/fa-solid-900.ttf', url = 'https://gitlab.com/akacross/autobind/-/raw/main/resource/fonts/fa-solid-900.ttf'},
    {path = 'fonts/SamsungSans-Medium.ttf', url = 'https://gitlab.com/akacross/autobind/-/raw/main/resource/fonts/SamsungSans-Medium.ttf'},
}

-- Self-heal list: every file of the release closure that is ours to serve,
-- fetched by deps when absent (lib/akacross/test/entry_check.lua checks it is
-- complete). Third-party libraries are not ours to redistribute and stay out.
-- Not DEPENDENCIES, whose order is the require sequence.
local OWN_FILES = {
    'akacross/carbJsonConfig.lua', 'akacross/chat.lua', 'akacross/config.lua',
    'akacross/cursor.lua', 'akacross/draw.lua', 'akacross/font_atlas.lua', 'akacross/fonts.lua',
    'akacross/imgui_funcs.lua', 'akacross/interface.lua', 'akacross/log.lua',
    'akacross/notifications.lua', 'akacross/overlay_client.lua', 'akacross/render.lua',
    'akacross/scale.lua', 'akacross/style.lua', 'akacross/ui.lua', 'akacross/window.lua', 'akacross/omp_browser.lua',
    'hitinformer/combat.lua', 'hitinformer/effects.lua', 'hitinformer/record.lua',
    'hitinformer/servers.lua', 'hitinformer/settings.lua',
    'akacross/deps.lua', 'akacross/hash.lua',
    'akacross/app.lua',
    'akacross/hotkeys.lua', 'akacross/keybinds.lua',
    'akacross/update_ui.lua', 'akacross/updater.lua',
    'akacross/claims.lua', 'akacross/rp.lua',
    'akacross/commands.lua',
    'akacross/perf.lua', 'akacross/perf_host.lua',   -- /perf, every mod at once
}

-- ---------------------------------------------------------------------------
-- Bootstrap (BOOT-2/3): the same bytes in every mod - only the identity locals
-- (MOD_ID, REPO_URL, RELEASE_REF), DEPENDENCIES and OWN_FILES above it differ.
-- lib/akacross/test/entry_check.lua fails any entry whose copy has drifted.
-- ---------------------------------------------------------------------------

-- Pinned to THIS release's tag, never a branch. A repair restores the bytes the
-- installed version shipped; fetching a missing file from main would install
-- newer code nobody asked for, which is an update - and updates are offered,
-- never pushed.
local LIB_URL = REPO_URL .. '/-/raw/' .. RELEASE_REF .. '/lib/'

-- Stage zero: fetch deps.lua itself when it is the file that is missing or too
-- old to run deps.prepare. Natives only - it repairs the thing it would import.
local function bootstrapDeps()
    if type(lua_thread) ~= 'table' or type(downloadUrlToFile) ~= 'function' then
        return false
    end
    local path = getWorkingDirectory() .. '\\lib\\akacross\\deps.lua'
    local probe = io.open(path, 'rb')
    local text = probe and probe:read('*a') or ''
    if probe then probe:close() end
    if text:find('function deps.prepare', 1, true) then return false end
    if #text > 0 then
        -- an old copy is replaced at most once per version: a tag still
        -- serving it must not be refetched every launch
        local markerDir = getWorkingDirectory() .. '\\config\\' .. MOD_ID
        local mf = io.open(markerDir .. '\\.depsboot', 'rb')
        local seen = mf and mf:read('*a')
        if mf then mf:close() end
        if seen == scriptVersion then return false end
        createDirectory(markerDir)
        mf = io.open(markerDir .. '\\.depsboot', 'wb')
        if mf then mf:write(scriptVersion); mf:close() end
    end

    print('[' .. shortName:upper() .. '] lib/akacross/deps.lua is ' .. (#text > 0 and 'too old' or 'missing') .. ' - fetching it, then repairing the rest')
    createDirectory(getWorkingDirectory() .. '\\lib')
    createDirectory(getWorkingDirectory() .. '\\lib\\akacross')
    local staging = path .. '.new'
    os.remove(staging)
    downloadUrlToFile(LIB_URL .. 'akacross/deps.lua', staging, function(_, status)
        if status == 6 then
            lua_thread.create(function()
                wait(750)   -- status 6 fires before the handle closes
                if not loadfile(staging) then os.remove(staging) return end
                os.remove(path)
                if not os.rename(staging, path) then
                    -- Wine/Windows: rename fails while any handle is open
                    local src = io.open(staging, 'rb')
                    local dst = src and io.open(path, 'wb')
                    if dst then dst:write(src:read('*a')); dst:close() end
                    if src then src:close() end
                    os.remove(staging)
                end
                thisScriptRef:reload()
            end)
        end
    end)
    return true
end

if bootstrapDeps() then
    function main() wait(-1) end
    return
end

-- Everything after stage zero is deps.prepare: sync against this release's
-- manifest (fetched once when absent), self-heal missing files, then load
-- DEPENDENCIES in order. `repairing` means a download is under way and the
-- script reloads when it lands, so this instance parks.
local okDeps, deps = pcall(require, 'akacross.deps')
if not (okDeps and type(deps) == 'table' and deps.prepare) then
    print('[' .. shortName:upper() .. '] cannot start - lib/akacross/deps.lua is unavailable')
    return
end
local modules, depReport, repairing = deps.prepare{
    label        = shortName:upper(),
    mod          = MOD_ID,
    version      = scriptVersion,
    manifestUrls = {   -- this version's manifest only; deps rejects any other version
        LIB_URL .. MOD_ID .. '/manifest.lua',
    },
    files        = OWN_FILES,
    baseUrl      = LIB_URL,
    markerDir    = getWorkingDirectory() .. '\\config\\' .. MOD_ID,
    reinstallUrl = REPO_URL .. '/-/releases',
    reload       = function() thisScriptRef:reload() end,
    dependencies = DEPENDENCIES,
}
if repairing then
    function main() wait(-1) end
    return
end
-- deps.load has already printed what is missing and installed a main() that
-- repeats it in chat; a module cannot abort the chunk that required it.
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
local combatM      = modules.combatM
local effectsM     = modules.effectsM
local recordM      = modules.recordM
local serversM     = modules.serversM
local rpM          = modules.rpM
local settingsM    = modules.settingsM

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
    -- The two feeds redraw at the monitor's refresh rate instead of 30 Hz:
    -- smoother fades, and a new hit shows up to a frame later rather than up
    -- to 33 ms. Off by default. The statistics stay at 30: nothing on them moves.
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
        -- not persisted open: a settings window that reopens itself every
        -- launch is a nuisance, and it is one command away
        Settings = new.bool(false),
    },
}

-- register() must see the defaults: cjc snapshots them for reset on first load
-- The binds: the Menu key only, which the bind set adds (unbound). The set is
-- made before the load, so it holds the shipped chords (akacross.hotkeys).
local Keybinds = {}
local bindSet = hotkeysM.set{binds = Keybinds, menu = Windows.states.Settings, log = log}

-- register() must see the defaults: cjc snapshots them for reset on first load.
-- The ranges are what the menu can set: a hand-edited or older file is clamped
-- back inside them on load, a wrong type goes back to its default.
-- The release (akacross.updater): the offer-only update flow every mod shares -
-- the check, the offer, /hinfo update, the update window, the "updated from X"
-- notice. Its state is config/hitinformer/update.json; the UI half is akacross.update_ui.
-- The in-game changelog (META-4), newest first: /hinfo version and the
-- "updated to" notice read it. Player-facing lines only.
local CHANGELOG = {
    ["2.0.3"] = {
        "Hides under open.mp's in-game server browser (F9) again with open.mp launcher 1.7, whose updated client it did not recognise.",
        "Uses a little less time per frame while it is on screen: the game's chat, dialog and pause state is checked up to ten times a second instead of every frame (still every frame while a menu is open).",
    },
    ["2.0.2"] = {
        "Hidden while open.mp's in-game server browser (F9) is open, so nothing draws over it; it comes back when the browser closes.",
    },
    ["2.0.1"] = {
        "The shipped hitmarker, hit sounds and fonts are fetched again when missing or republished.",
        "A missing or damaged file is repaired from this version's own copy, never a newer one.",
        "Settings save after a change instead of every second.",
        "The server is recognised the same way as by every akacross mod; names stay out of the feed on the listed roleplay servers.",
        "A Menu key you can bind to open this window (unbound by default).",
        "Updates are offered, never installed on their own: Interface tab > Updates shows what an update would download, and /hinfo update installs it. Checking at startup is off by default.",
        "Menus and on-screen panels redraw only when something changes or you use them, which leaves more frames for the game; /perf shows what every akacross mod costs per frame.",
        "A key you have just bound no longer fires on the same press that bound it.",
        "Closing the game no longer releases graphics objects into a device that is shutting down (a crash on exit).",
        "The hit feeds and statistics move and resize only while you edit the layout (Interface tab > Edit layout for this mod, Edit all mods for every mod at once, or /layout): drag to move, scroll over it to resize, Escape or Done to finish. Opening the settings window no longer makes it movable.",
        "Hit feed > Match refresh rate (off by default): the feeds redraw at your monitor's refresh rate instead of 30 times a second - smoother fades, and a hit shows a little sooner.",
        "While the settings window is open or you edit the layout, every overlay shows where it goes - switched off too, marked (off) - with sample lines in an empty feed.",
        "/hinfo version shows this list.",
    },
}

local release = updaterM.release{
    changeLog = CHANGELOG,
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
        conform = function(t) if t.Font == '' then t.Font = 'Arial' end end}})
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

--[[
    Point the registry back at the config's cdata after a reset. cjc normally
    copies in place, but its fallback path replaces the object, and a window
    holding the old one keeps drawing detached from its own settings.
]]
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
    THE TEMPLATES. While the settings window is open or the layout is edited
    every overlay is drawn where it will be - switched off too, and with the
    mod switched off - with a caption and an outline: an empty feed fills with
    as many sample lines as the Lines setting shows, formatted exactly as a
    real line would be on this server (with or without who), and the
    statistics show their live numbers. The caption says "(off)" for one that
    will not show in play, and "drag to move" only while it can be dragged.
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

-- The overlays preview (sample lines, the template outline) while the
-- settings window is open or the layout is being edited, so an empty feed can
-- still be seen and placed.
local function settingsOpen() return Windows.states.Settings[0] or windowM.editing() end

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
        -- Always open: the Overlays switch is read in conditions instead, by
        -- key (a reset may replace the cdata), so a switched-off overlay can
        -- still be shown while it is placed (settingsOpen: the menu or the
        -- layout edit), with sample lines.
        open = new.bool(true),
        conditions = function()
            if isPauseMenuActive() then return false end
            return settingsOpen() or (allowed() and Overlays[key][0] and visible())
        end,
        pos = Windows.positions[key],
        pivot = pivot,
        size = imgui.ImVec2(0, 0),
        -- Moved and resized only while the layout is edited (Interface tab:
        -- Edit layout / Edit all mods, or /layout), so a stray click in a
        -- fight cannot shove it across the screen. The wheel sets the overlay
        -- text scale, which all three share.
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
        log.error("effects pass failed: %s", tostring(err))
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
    params = params or ''
    -- `/hinfo log [level|area]`: what reaches chat (akacross.log). The damage
    -- log itself is the Log tab.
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
    -- `/hinfo log [level|area]`: what reaches chat (akacross.log, the family's
    -- log subcommand). The damage log itself is the Log tab.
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

    -- Every frame for the bind poll (a press lasts one); the rest keeps its
    -- old 100 ms cadence, since the drawing is in the present and the OnFrame.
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
    -- An armed rebind takes the key first (Escape included: it cancels the
    -- rebind rather than closing the menu).
    if bindSet:message(msg, wparam) then return end
    -- Escape closes the focused menu instead of opening the game's pause screen.
    if windowM.escapeKey(msg, wparam, lparam) then return end
end

function onScriptTerminate(scr, quitGame)
    if scr ~= thisScriptRef then return end
    -- Close the exit gate first: everything below can fault, and nothing may
    -- still be drawing while it does.
    terminating = true
    pcall(cmdM.release, quitGame)   -- our chat commands; none while the game quits
    effectsOn = false
    pcall(flushLog)
    pcall(function() cfg:flush() end)   -- file I/O, safe on quit too
    pcall(effectsM.shutdown)
end
