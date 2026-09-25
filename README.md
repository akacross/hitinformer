# hitinformer

Damage numbers, a hitmarker, hit sounds, a hit feed and session statistics for
SA-MP deathmatch - built on the shared akacross MoonLoader runtime.

It only ever uses **your own** shots and the damage the game reports for you,
and on roleplay servers it keeps to what you could see anyway.

![The hitinformer settings window](media/menu.png)

## What it shows

| Feature | Details |
|---|---|
| Damage numbers | Float up and fade over the player you hit. They show the real damage, at the exact point your bullet hit (with lag compensation), or on the body part that was hit (without). Font, size, style, colour and motion are configurable. |
| Hitmarker | Drawn on the hit point. Any PNG in `resource/hitmarkers/` can be picked. |
| Hit sounds | One for damage you deal, one for damage you take. Any mp3, wav or ogg in `resource/audio/hitsounds/`. |
| Hit feed | Two small overlays: the hits you dealt and the hits you took - damage, who (name[id]), weapon, body part and distance. On roleplay servers the feed leaves out who, and an attacker's distance. |
| Statistics | Accuracy, shots, vehicle hits, misses, and damage dealt and taken this session. |
| Damage log | This session in the Log tab, and one file per day in `logs/hitinformer/`. |

![Damage numbers and hitmarkers](media/effects.png)

## What it does not do, on purpose

- **No bullet tracers.** Nothing reads other players' shots, so there is no
  way to see where anyone fired from.
- **No names or ids in the damage log**, on any server. It records how much,
  with what and where on the body - never who.
- **No log of other players' fights.**

## Roleplay servers

On **Unity Roleplay**, **Horizon** and **Lawless**, knowing a player's name or
id at a distance where no nametag would show it is metagaming, and it gets
people banned. On those servers the hit feed never shows a name, an id or how
far away an attacker was. Everything else - damage numbers, the hitmarker, hit
sounds, the feed itself, statistics and the damage log - works as usual.

The list is fixed in the code (`lib/hitinformer/servers.lua`); it is not a
setting. Until the game has told the script which server it is on, the feed
treats it as a listed one.

## Install

Drop the contents of the zip into your `moonloader` folder, keeping the tree.
Everything it needs is included.

```
moonloader/
  hitinformer.lua
  lib/hitinformer/...
  lib/akacross/...
  lib/samp/...
  lib/...
  resource/hitmarkers/cross.png
  resource/audio/hitsounds/tick.wav, thud.wav
  resource/fonts/...
```

Requires SAMPFUNCS (SAMP.Lua does), MoonLoader 0.26+, and GTA:SA 1.0 US.

## Commands

| Command | Does |
|---|---|
| `/hinfo` | Opens the settings window |
| `/hinfo on`, `/hinfo off` | Master switch |
| `/hinfo stats` | This session's accuracy and damage in chat |
| `/hinfo reset` | Starts the statistics from zero |
| `/hinfo log [level\|area]` | What the mod reports in chat (the shared akacross log) |
| `/hinfo help` | Lists the commands |

## Settings

The window uses the same status card, title bar, tabs, Interface scale control,
cursor handling and config layer as the other akacross mods.

While it is open, everything shows a template where it will be drawn: a sample
damage number and hitmarker loop at your aiming crosshair, and the feed and
statistics overlays appear with a caption, an outline and sample lines, ready
to be dragged into place.

| Tab | Holds |
|---|---|
| Damage | Damage numbers (position, motion, font, size, style, colour) and the hitmarker |
| Feed | The dealt and taken feeds, names and ids on or off, their length and look, and the statistics overlay |
| Sound | The dealt and taken hit sounds and their volume |
| Log | The damage log for this session, with a filter and copy |
| Interface | UI scale and overlay text size |
| About | Version, credit and licence |

Settings are stored in `config/hitinformer/`.

## Credits

- Based on **Musaigen**'s *Absolute Damage Informer* (2019) - the idea and the
  feature set are his. hitinformer is a rewrite from scratch; none of the
  original's code, sounds or images are included.
- Bundled libraries: [mimgui](https://github.com/THE-FYP/mimgui) and
  [SAMP.Lua](https://github.com/THE-FYP/SAMP.Lua) by FYP,
  [Dear ImGui](https://github.com/ocornut/imgui) by Omar Cornut and
  [cimgui](https://github.com/cimgui/cimgui), the MoonLoader libraries by
  BlastHack Team, CarboneumJsonConfig by Corenale, and the
  [Font Awesome Free](https://fontawesome.com/license/free) icon font. Their
  licences and notices are in [THIRD-PARTY.md](THIRD-PARTY.md).
- The hitmarker and hit sounds in `resource/` were made for this release and
  are covered by the GPL like the rest of it.

## Licence

Copyright (C) 2026 akacross.

GPL-3.0. See [LICENSE](LICENSE). The bundled third-party components
keep their own licences; see [THIRD-PARTY.md](THIRD-PARTY.md).
