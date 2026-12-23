# Third-party notices

This repository contains only the editor's own source code. The components below
are **not included**; they are obtained separately by the user.

## NAudio 1.10.0 (playback)
- License: MIT License, Copyright (c) Mark Heath and contributors.
- Source: https://github.com/naudio/NAudio
- How it is obtained: `Install_NAudio.cmd` / `Modules/Install-NAudio.ps1` downloads the
  official package from NuGet (https://www.nuget.org/packages/NAudio/1.10.0) and places
  `NAudio.dll` in `Lib\`. The editor works without it, but playback is disabled.

## FFmpeg (optional: OGG / XA / compressed WAV decoding, waveform, BPM diagnosis, OGG export, sound adjust)
- FFmpeg is **not bundled and not downloaded** by this project.
- FFmpeg is licensed under the LGPL or GPL depending on how it was built;
  see https://ffmpeg.org/legal.html. Users install it themselves and point the
  editor to `ffmpeg.exe` (the editor asks the first time it is needed).
- The editor only runs `ffmpeg.exe` as a separate program; it does not link to it.
