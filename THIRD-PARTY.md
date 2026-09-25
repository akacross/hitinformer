# Third-party components

hitinformer itself is GPL-3.0 (see `LICENSE`). The components below
are bundled with it and keep their own licences.

## MIT-licensed

| Component | Files | Copyright |
|---|---|---|
| mimgui | `lib/akacross/mimgui/` | Copyright (c) 2018 FYP |
| cimgui | compiled into `lib/akacross/mimgui/*/cimguidx9_*.dll` | Copyright (c) 2015 Stephan Dilly |
| Dear ImGui | compiled into `lib/akacross/mimgui/*/cimguidx9_*.dll` | Copyright (c) 2014-2025 Omar Cornut |
| SAMP.Lua | `lib/samp/` | Copyright (c) 2016 FYP @ BlastHack Team |
| MoonLoader libraries | `lib/moonloader.lua`, `lib/vkeys.lua`, `lib/inicfg.lua`, `lib/sampfuncs.lua`, `lib/vector3d.lua`, `lib/game/`, `lib/windows/` | Copyright (c) 2016-2019 BlastHack Team |

Each of the above is provided under the following terms:

```
Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## Font Awesome Free

`resource/fonts/fa-solid-900.ttf` is Font Awesome Free 5 by Fonticons, Inc.,
licensed under the SIL Open Font License 1.1
(https://fontawesome.com/license/free). `lib/fAwesome5.lua` maps its icon names
to codepoints.

## Other

- `lib/akacross/carbJsonConfig.lua` is a fork of CarboneumJsonConfig by
  Corenale (kekwait.su), which builds on dkjson (David Kolf), lbase64
  (iskolbin) and ffi-reflect (Peter Cawley).
- `resource/fonts/SamsungSans-Medium.ttf` is Samsung Sans by Samsung.
