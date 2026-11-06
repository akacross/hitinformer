--[[
    hitinformer.settings - the Damage, Feed, Sound, Log and About tabs (the
    entry wires the shared Interface tab). Settings, Damage, Sounds and Overlays
    are read as globals at call time, so a reset that replaces cdata is picked
    up next frame; everything else comes through setup(). Combos are BeginCombo
    + Selectable, so no C string array has to be kept alive across a rescan.
]]

local M = { _VERSION = '0.3.0' }

local ffi = require('ffi')
local imgui = require('akacross.mimgui')
local scaleM = require('akacross.scale')
local imgui_funcs = require('akacross.imgui_funcs')
local style = require('akacross.style')
local uiM = require('akacross.ui')

local new = imgui.new
local tooltip = imgui_funcs.CustomTooltip

-- ---------------------------------------------------------------------------
-- Setup
-- ---------------------------------------------------------------------------
local env = {}

--[[
    setup{effects =, record =, combat =, servers =, files =, rescan =,
          soundPath =, markerDir =, soundDir =, markDirty =, relative =,
          version =, url =}

    files()        -> soundNames, markerNames (Lua arrays, sorted)
    rescan()       re-reads both folders
    markDirty()    the config changed; the entry saves it shortly
    relative(path) -> the path as shown to the user (from moonloader\)
]]
function M.setup(opts)
    for k, v in pairs(opts) do env[k] = v end
    return M
end

local function dirty() if env.markDirty then env.markDirty() end end

--- {'a', 'b', 'c'} -> "a, b and c"
local function listText(list)
    if #list <= 1 then return list[1] or '' end
    return table.concat(list, ', ', 1, #list - 1) .. ' and ' .. list[#list]
end

local function shown(path)
    if not path then return '' end
    return env.relative and env.relative(path) or path
end

-- ---------------------------------------------------------------------------
-- Widgets
-- ---------------------------------------------------------------------------
local function checkbox(label, id, cdata, tip)
    local changed = imgui.Checkbox(("%s %s##%s"):format(label, cdata[0] and "On" or "Off", id), cdata)
    if tip then tooltip(tip) end
    if changed then dirty() end
    return changed
end

--- A fixed list of choices over an int cdata. `items` is built once:
--- {{label = 'On screen', id = 'On screen##place1'}, ...}
local function choices(labels, idPrefix)
    local items = {}
    for i, label in ipairs(labels) do
        items[i] = {label = label, id = ('%s##%s%d'):format(label, idPrefix, i)}
    end
    return items
end

local function choice(id, cdata, items)
    local changed = false
    local current = items[cdata[0] + 1] or items[1]
    if imgui.BeginCombo(id, current.label) then
        for i, item in ipairs(items) do
            if imgui.Selectable(item.id, cdata[0] == i - 1) then
                if cdata[0] ~= i - 1 then changed = true end
                cdata[0] = i - 1
            end
        end
        imgui.EndCombo()
    end
    if changed then dirty() end
    return changed
end

--- A file picked from a folder listing. Returns the new name or nil.
local function fileChoice(id, current, names)
    local picked
    if imgui.BeginCombo(id, (current and current ~= '') and current or '<none>') then
        for i, name in ipairs(names) do
            if imgui.Selectable(name .. '##' .. i, name == current) and name ~= current then
                picked = name
            end
        end
        if #names == 0 then imgui.TextDisabled('The folder is empty') end
        imgui.EndCombo()
    end
    return picked
end

local PLACEMENT = choices({'Where it appeared', 'On the player'}, 'place')
local MOTION = choices({'Float up', 'Stay in place'}, 'motion')

local FONT_FLAGS = {
    {key = 'FontBold',   label = 'Bold'},
    {key = 'FontItalic', label = 'Italic'},
    {key = 'FontBorder', label = 'Border'},
    {key = 'FontShadow', label = 'Shadow'},
}

-- One colour buffer per editor, allocated once rather than per frame.
local buffers = {
    damage = new.float[4](0, 0, 0, 0),
    background = new.float[4](0, 0, 0, 0),
    imgui = new.bool(false),
}

-- ---------------------------------------------------------------------------
-- Damage
-- ---------------------------------------------------------------------------
local function renderDamage()
    local d = Damage
    style.section("Damage numbers")
    checkbox("Damage numbers", "hiNumbers", d.Numbers,
        "Show how much damage each hit did, over the player you hit.")
    checkbox("Add up hits on a player", "hiStack", d.Stack,
        "One number per player that adds up while you keep hitting them, and one hitmarker.\n"
        .. "Off: a number and a hitmarker for every hit. In a fight that puts dozens on screen,\n"
        .. "which costs frames.")

    style.labelled("Position")
    choice("##hiPlacement", d.Placement, PLACEMENT)
    style.endLabelled()
    tooltip("Where it appeared: the number stays at the spot it was shown, so it drifts across the screen when you turn.\n"
        .. "On the player: the number follows the player you hit.")

    style.labelled("Motion")
    choice("##hiMotion", d.Motion, MOTION)
    style.endLabelled()
    tooltip("Float up: the number rises while it fades out.\nStay in place: it only fades.")

    style.labelled("Font")
    local picked = uiM.fontCombo("##hiFont", d.Font)
    style.endLabelled()
    tooltip("The typeface the numbers are drawn in.")
    if picked then
        d.Font = picked
        env.effects.fontChanged()
        dirty()
    end

    style.labelled("Size")
    if imgui.SliderInt("##hiFontSize", d.FontSize, 8, 40) then
        env.effects.fontChanged()
        dirty()
    end
    style.endLabelled()
    tooltip("Font size, in points.")

    imgui.Text("Style")
    imgui.SameLine(scaleM.f(style.LABEL_W))
    for i, flag in ipairs(FONT_FLAGS) do
        if i > 1 then imgui.SameLine() end
        if imgui.Checkbox(flag.label .. "##hi" .. flag.key, d[flag.key]) then
            env.effects.fontChanged()
            dirty()
        end
    end

    imgui.Text("Colour")
    imgui.SameLine(scaleM.f(style.LABEL_W))
    if uiM.editColor("##hiDamageColor", buffers.damage, d.Color, "", true) then dirty() end
    tooltip("Colour and opacity of the numbers.")
    imgui.TextDisabled("While this window is open a sample number and hitmarker loop at your aiming")
    imgui.TextDisabled("crosshair - where hits land. Drag this window aside if it covers them.")

    style.section("Hitmarker")
    checkbox("Hitmarker", "hiMarker", d.Marker,
        "Show a marker where your bullet hit a player. With lag compensation off the server sends no hit point, so the marker sits on the body part instead.")

    local _, markers = env.files()
    style.labelled("Image")
    local file = fileChoice("##hiMarkerFile", d.MarkerFile, markers)
    style.endLabelled()
    tooltip("PNG images from " .. shown(env.markerDir))
    if file then
        d.MarkerFile = file
        env.effects.markerChanged()
        dirty()
    end
    imgui.SameLine()
    if imgui.Button("Rescan##hiMarkers") then env.rescan() end
    tooltip("Read the folder again after adding or removing images.")

    style.labelled("Size")
    if imgui.SliderInt("##hiMarkerSize", d.MarkerSize, 8, 64, "%d px") then dirty() end
    style.endLabelled()

    -- env.renderer: {available(), get(), set(name)}; the switch lands on the next present
    local r = env.renderer
    if r then
        style.section("Drawing")
        if r.available() then
            buffers.imgui[0] = r.get() == 'imgui'
            if imgui.Checkbox("ImGui renderer##hiImgui", buffers.imgui) then
                r.set(buffers.imgui[0] and 'imgui' or 'native')
            end
            tooltip("Draws the damage numbers and hitmarkers through ImGui instead of the\n"
                .. "game renderer: smoothed edges and proper transparency, as hud's ImGui renderer.")
        else
            imgui.TextDisabled("ImGui renderer unavailable (akacross.draw_imgui did not load)")
        end
    end
end

-- ---------------------------------------------------------------------------
-- Feed
-- ---------------------------------------------------------------------------
local statsCache = {version = -1, lines = {}}

local function statsLines()
    local s = env.combat.stats()
    if statsCache.version ~= s.version then
        statsCache.version = s.version
        statsCache.lines = {
            ("Accuracy %d%%   (%d of %d shots hit a player)"):format(
                math.floor(env.combat.accuracy() + 0.5), s.players, s.shots),
            ("Vehicles %d   Missed %d"):format(s.vehicles, s.missed),
            ("Damage dealt %s   taken %s"):format(
                env.record.damageText(s.dealt), env.record.damageText(s.taken)),
        }
    end
    return statsCache.lines
end
M.statsLines = statsLines

local function renderFeed()
    local o = Overlays
    style.section("Hit feed")
    checkbox("Damage dealt", "hiFeedDealt", o.Dealt,
        "A short list of the hits you dealt: damage, weapon, body part and distance.")
    imgui.SameLine()
    checkbox("Damage taken", "hiFeedTaken", o.Taken,
        "A short list of the hits you took: damage, weapon and body part.")

    checkbox("Names and ids", "hiFeedNames", o.Names,
        "Show who you hit and who hit you (name[id]), and how far away an attacker was.\n"
        .. "Never shown on " .. listText(env.servers.LIST) .. ": knowing a player's "
        .. "name or id at a distance is metagaming there. Never written to the damage log.")
    if env.servers.restricted() then
        imgui.SameLine()
        imgui.TextDisabled(env.servers.matched() and "hidden on this server" or "hidden until connected")
    end

    style.labelled("Lines")
    if imgui.SliderInt("##hiFeedLines", o.Lines, 1, 8) then dirty() end
    style.endLabelled()
    tooltip("How many hits each feed shows at once. 1 shows only the latest.")

    style.labelled("Show for")
    if imgui.SliderFloat("##hiFeedDuration", o.Duration, 1.0, 10.0, "%.1f s") then dirty() end
    style.endLabelled()
    tooltip("How long a line stays before it fades out.")

    checkbox("Background", "hiFeedBg", o.ShowBackground, "Draw a panel behind the feeds and the statistics.")
    if o.ShowBackground[0] then
        imgui.SameLine()
        if uiM.editColor("##hiFeedBgColor", buffers.background, o.BackgroundColor, "", true) then dirty() end
        tooltip("Panel colour and opacity.")
    end
    style.labelled("Rounding")
    if imgui.SliderFloat("##hiFeedRounding", o.Rounding, 0.0, 12.0, "%.0f") then dirty() end
    style.endLabelled()

    checkbox("Match refresh rate", "hiFeedMatchRefresh", o.MatchRefresh,
        "Redraw the feeds at your monitor's refresh rate instead of 30 times a second:\n"
        .. "smoother fades, and a new hit shows a little sooner, on a 120 or 144 Hz screen,\n"
        .. "for a little frame time. No difference on a 60 Hz screen.")

    imgui.TextDisabled("While this window is open the feeds show a sample; Edit layout moves them.")
    imgui.TextDisabled("Text size is the overlay scale on the Interface tab.")

    style.section("Statistics")
    checkbox("Statistics", "hiStats", o.Stats,
        "Your accuracy, shots and damage this session, in a small overlay.")
    imgui.SameLine()
    if imgui.Button("Reset counters##hiStatsReset") then env.combat.resetStats() end
    tooltip("Start counting from zero. Counters also start at zero every game session.")
    for _, line in ipairs(statsLines()) do imgui.TextDisabled("%s", line) end
    imgui.TextDisabled("Shots are only counted with lag compensation on (the server's bullet sync).")
end

-- ---------------------------------------------------------------------------
-- Sound
-- ---------------------------------------------------------------------------
local function soundRow(label, id, enabled, fileKey, volume, tip)
    local s = Sounds
    checkbox(label, id, enabled, tip)
    local sounds = env.files()
    style.labelled("Sound")
    local file = fileChoice("##" .. id .. "File", s[fileKey], sounds)
    style.endLabelled()
    if file then s[fileKey] = file; dirty(); env.effects.preloadSounds() end
    imgui.SameLine()
    if imgui.Button("Play##" .. id) then
        env.effects.playSound(env.soundPath(s[fileKey]), volume[0])
    end
    tooltip("Play it now at this volume.")
    style.labelled("Volume")
    if imgui.SliderFloat("##" .. id .. "Volume", volume, 0.0, 1.0, "%.2f") then dirty() end
    style.endLabelled()
end

local function renderSound()
    local s = Sounds
    style.section("Hit sounds")
    soundRow("Damage dealt", "hiSndDealt", s.Dealt, 'DealtFile', s.DealtVolume,
        "Play a sound every time you damage a player.")
    imgui.Spacing()
    soundRow("Damage taken", "hiSndTaken", s.Taken, 'TakenFile', s.TakenVolume,
        "Play a sound every time you are damaged by a player.")
    imgui.Spacing()
    if imgui.Button("Rescan##hiSounds") then env.rescan() end
    tooltip("Read the folder again after adding or removing sounds.")
    imgui.TextDisabled("%s", "mp3, wav or ogg files in " .. shown(env.soundDir))
    imgui.TextDisabled("Sounds play through the game's audio device, so game sound must be on.")
end

-- ---------------------------------------------------------------------------
-- Log
-- ---------------------------------------------------------------------------
local filterBuf = new.char[64]()

local function renderLog()
    checkbox("Damage log", "hiLog", Settings.Log,
        "Keep a line for every hit you deal and take: time, damage, weapon, body part and (for your hits) distance. No player names or ids are ever recorded.")
    local path = env.record.logPath()
    if path then
        imgui.SameLine()
        imgui.TextDisabled("%s", shown(path))
    end

    imgui.PushItemWidth(-1)
    imgui.InputTextWithHint("##hiLogFilter", "Filter", filterBuf, ffi.sizeof(filterBuf))
    imgui.PopItemWidth()

    local lines, lower = env.record.logLines()
    if imgui.Button("Copy all##hiLog") and lines[1] then
        setClipboardText(table.concat(lines, '\n'))
    end
    tooltip("Copy every line of this session to the clipboard.")
    imgui.SameLine()
    if imgui.Button("Clear##hiLog") then env.record.clearLog() end
    tooltip("Clear this list. The log file is kept.")

    if imgui.BeginChild("##hiLogLines", imgui.ImVec2(0, 0), true) then
        local needle = ffi.string(filterBuf):lower()
        local shown = 0
        for i = #lines, 1, -1 do
            if needle == '' or lower[i]:find(needle, 1, true) then
                shown = shown + 1
                imgui.TextUnformatted(lines[i])
                if imgui.IsItemClicked(0) then setClipboardText(lines[i]) end
            end
        end
        if shown == 0 then
            imgui.TextDisabled(lines[1] and "No line matches the filter." or "No hits yet this session.")
        end
    end
    imgui.EndChild()
end

-- ---------------------------------------------------------------------------
-- About
-- ---------------------------------------------------------------------------
local aboutTitle

local function renderAbout()
    aboutTitle = aboutTitle or ("hitinformer v%s"):format(tostring(env.version or '?'))
    imgui.Text("%s", aboutTitle)
    imgui.TextWrapped("%s", "Damage numbers, a hitmarker, hit sounds, a hit feed and session statistics "
        .. "for deathmatch. Only your own shots and the damage the game reports for you are used.")

    style.section("Credit")
    imgui.TextWrapped("%s", "Based on Musaigen's Absolute Damage Informer (2019) - the idea and the "
        .. "feature set are his. This version is a rewrite from scratch; none of the original's code, "
        .. "sounds or images are used.")

    style.section("Fair play")
    imgui.TextWrapped("%s", "On " .. listText(env.servers.LIST) .. " the hit feed never shows a player's "
        .. "name or id, or how far away an attacker was; everything else works as usual. On every server: "
        .. "no bullet tracers, no log of other players' hits, and no names or ids in the damage log.")
    local name = env.servers.name()
    if name then
        imgui.TextDisabled("%s", "This server: " .. name .. (env.servers.matched() and " (listed)" or " (not listed)"))
    else
        imgui.TextDisabled("Not connected to a server yet.")
    end

    style.section("Licence")
    imgui.TextWrapped("%s", "GPL-3.0. Copyright (C) 2026 akacross.")
    if env.url then
        imgui.TextDisabled("%s", env.url)
        if imgui.IsItemClicked(0) then setClipboardText(env.url) end
        tooltip("Click to copy the link.")
    end
end

-- ---------------------------------------------------------------------------
-- The tab list
-- ---------------------------------------------------------------------------
local function withIcon(icon, label)
    local glyph = uiM.icon(icon)
    if glyph == '' then return label end
    return glyph .. '  ' .. label
end

--- {id, label, draw}; the entry appends its Interface tab and draws them all
--- with style.tabBodies. Labels are built once, after the icon font is known.
function M.tabs()
    return {
        {id = 'damage',  label = withIcon('CROSSHAIRS', 'Damage'),  draw = renderDamage},
        {id = 'feed',    label = withIcon('STREAM', 'Feed'),        draw = renderFeed},
        {id = 'sound',   label = withIcon('VOLUME_UP', 'Sound'),    draw = renderSound},
        {id = 'log',     label = withIcon('FILE_ALT', 'Log'),       draw = renderLog},
    }
end

--- The Damage tab's font list, read before the menu first opens.
function M.preload()
    require('akacross.fonts').families()
end

--- Last in the bar, after the entry's Interface tab.
function M.aboutTab()
    return {id = 'about', label = withIcon('INFO_CIRCLE', 'About'), draw = renderAbout}
end

return M
