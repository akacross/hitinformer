# Changelog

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
