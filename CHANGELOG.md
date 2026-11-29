# Changelog

## 2.1.5

hitinformer now updates from akacross's own server. It behaves as before.

- **Updates and repairs come from updates.akacross.com** instead of GitLab, which kept refusing players with rate limits. If that server is down, the same files come from this GitHub repository.
- **Built on shared runtime 1.4.0**, which brings that fallback to every akacross mod.
- **Manifest.** Every file is pinned to v2.1.5 and the runtime files to runtime v1.4.0, with hashes, so a modified or missing file is repaired from the release.

## 2.1.4

Built on shared runtime 1.3.0. hitinformer behaves as before.

- **Interface code on the Dear ImGui 1.93.1 API.** `/hinfo` runs on whichever mimgui build you picked (1.72 by default) through the runtime's compatibility layer.
- **Shared runtime 1.3.0.** Updates and downloads go through the runtime's built-in HTTPS client.
- **Manifest.** Every file is pinned to v2.1.4 and the runtime files to runtime v1.3.0, with hashes, so a modified or missing file is repaired from the release.

## 2.0.3

Shared-runtime catch-up: hitinformer stays out of the way of open.mp launcher 1.7's in-game server browser too, and costs less per frame while it is on screen.

- **Hidden while open.mp's in-game server browser (F9) is open, with open.mp launcher 1.7 too.** The launcher's updated client was not recognised, so hitinformer drew over the browser again. Without open.mp nothing changes.
- **Uses a little less time per frame while it is on screen**: the game's chat, dialog and pause state is checked up to ten times a second instead of every frame, and still every frame while a menu is open.

## 2.0.2

Shared-runtime catch-up: hitinformer stays out of the way of open.mp's in-game server browser.

- **Hidden while open.mp's in-game server browser (F9) is open**, so nothing draws over it; it comes back when the browser closes. Without open.mp nothing changes.

## 2.0.1

Every overlay shows while you place it, and the hit feeds can follow your monitor's refresh rate.

- The shipped hitmarker, hit sounds and fonts are fetched again when missing or republished.
- A missing or damaged file is repaired from this version's own copy, never a newer one.
- Settings save after a change instead of every second.
- **The server is recognised the same way as by every akacross mod**; names stay out of the feed on the listed roleplay servers.
- A Menu key you can bind to open this window (unbound by default).
- **Updates are offered, never installed on their own**: Interface tab > Updates shows what an update would download, and `/hinfo update` installs it. Checking at startup is off by default.
- Menus and on-screen panels redraw only when something changes or you use them, which leaves more frames for the game; `/perf` shows what every akacross mod costs per frame.
- A key you have just bound no longer fires on the same press that bound it.
- Closing the game no longer releases graphics objects into a device that is shutting down (a crash on exit).
- The hit feeds and statistics move and resize only while you edit the layout (Interface tab > Edit layout for this mod, Edit all mods for every mod at once, or `/layout`): drag to move, scroll over it to resize, Escape or Done to finish. Opening the settings window no longer makes it movable.
- Hit feed > Match refresh rate (off by default): the feeds redraw at your monitor's refresh rate instead of 30 times a second - smoother fades, and a hit shows a little sooner.
- While the settings window is open or you edit the layout, every overlay shows where it goes - switched off too, marked (off) - with sample lines in an empty feed.

## 2.0.0

First public release.

- Rewritten from scratch on the shared `akacross` runtime: the settings window,
  title bar, status card, Interface tab, cursor handling, notifications, config
  (`config/hitinformer/`) and logging are the same ones the other akacross mods
  use.
- Damage numbers and the hitmarker are drawn through `akacross.draw`, layered
  with other mods by the shared overlay host when one is installed. Fonts come
  from a shared cache, so changing them no longer leaks a font.
- Damage numbers show the real damage at the exact point your bullet hit.
  Without lag compensation they sit on the body part that was hit instead.
- The hit feed says who you hit and who hit you (name[id]), and the
  statistics overlay tracks accuracy and damage. Both are dragged into place
  while the settings window is open, where every drawing shows a template.
- On Unity Roleplay, Horizon and Lawless the feed never shows names, ids or an
  attacker's distance; everything else works as usual. The list is fixed in
  the code.
- Only your own shots and the damage the game reports for you are read. There
  are no bullet tracers, no log of other players' hits, and no names or ids in
  the damage log on any server.
- New hitmarker (`resource/hitmarkers/cross.png`) and hit sounds
  (`resource/audio/hitsounds/tick.wav`, `thud.wav`), made for this release.
- Based on Musaigen's Absolute Damage Informer (2019). None of its code, sounds
  or images are included.
