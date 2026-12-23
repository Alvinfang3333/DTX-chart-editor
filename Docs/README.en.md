# DTX Chart Editor v0.9.2

[繁體中文](../README.md)

A drum chart (DTX) editor for DTXMania 4.19, written in Windows PowerShell 5.1 + WPF
(Windows 10/11). **BETA: always edit a copy of your chart.**

Author: **一條海參** (the author mark in the main window must be kept, see `LICENSE`).

## Requirements

| Item | Needed? | Notes |
|---|---|---|
| Windows 10 / 11 | required | macOS and Linux are not supported |
| Windows PowerShell 5.1, .NET Framework 4.x | required | built into Windows 10 / 11, **nothing to install**. PowerShell 7 does not replace 5.1; both can be installed |
| **NAudio 1.10** | for playback, **download it yourself** | answer "Yes" on the first start and it is downloaded for you, see below |
| **FFmpeg (`ffmpeg.exe`)** | for OGG / MP3 and others and for "🎚 Sound adjust", **download it yourself** | not included and never downloaded automatically, see below |
| DTXMania | optional | only for the "🎮 Play in DTXMania" preview or to play the chart in the game |

- **No** administrator rights and **no** PowerShell modules or plug-ins are needed.
- Use a folder you can write to (Desktop, Documents), **not `C:\Program Files`**: settings and logs are stored in the editor's own folder.

## Installation

1. On GitHub choose **Code → Download ZIP**, or take the ZIP from **Releases**.
2. **Unblock it**: right-click the ZIP → Properties → tick "Unblock" → OK. Skip this if the option is not there.
3. Extract into a **new folder**. Do not overwrite an older version and do not run it from inside the ZIP.
4. Double-click `Start_Editor.cmd`. The black console hides itself once the editor is open.
5. Answer "**Yes**" when asked to download NAudio (needs internet).
6. For OGG or MP3, add `ffmpeg.exe` as described below.

### NAudio (playback)
- **Automatic**: answer "Yes" on the first start, or run `Install_NAudio.cmd` later. Version 1.10 is downloaded from the official NuGet site to `Lib\NAudio.dll`.
- **Manual**: download the package from https://www.nuget.org/packages/NAudio/1.10.0, rename it to `.zip`, extract it and copy `lib\net35\NAudio.dll` into `Lib\`. **Only version 1.10 works.**
- Without NAudio you can still edit and save, but not play the chart; "✂ Audio trim" needs it too.

### FFmpeg (OGG, MP3)
1. Go to https://ffmpeg.org/download.html and follow a Windows link. If you have DTXMania Toolbox, its `ffmpeg.exe` works too.
2. Put `ffmpeg.exe` in the top level of the editor folder, next to `Start_Editor.cmd`.

It can also stay elsewhere: the editor asks for `ffmpeg.exe` the first time it is needed and remembers the place in `FFmpeg_Path.txt`; a copy in your PATH is found too.

| Without FFmpeg | |
|---|---|
| works | editing, saving, preview and playback of plain WAV, waveform and trimming of WAV (WAV output only) |
| does not work | preview / playback of OGG, XA and compressed WAV, trimming OGG / MP3, OGG output, BPM diagnosis, automatic BPM when adding a BGM, 🎚 Sound adjust |

## Permissions and security warnings

The files are not digitally signed, so Windows may show a warning. Everything is readable source code; check it before you run it if you like.

- **"Windows protected your PC" (SmartScreen)**: More info → Run anyway.
- **"The publisher could not be verified"**: make sure the file comes from this project, then choose Run.
- **Already extracted without unblocking?** Open PowerShell in the editor folder and run this line (it only affects this folder):

```powershell
Get-ChildItem -Recurse | Unblock-File
```

- **Do not change the PowerShell execution policy**: the `.cmd` files already start with `-ExecutionPolicy Bypass`, which counts for that one run and changes no system setting. Please do not set the system to `Unrestricted` for this editor.
- **Company or school PCs** that restrict PowerShell by Group Policy cannot run it; ask the administrator. `Get-ExecutionPolicy -List` shows it: `MachinePolicy` or `UserPolicy` is not `Undefined`.
- **Network**: the editor only goes online when you agree to download NAudio. The 💬 DC link opens in your browser.

## Troubleshooting

| Problem | What to do |
|---|---|
| No playback, `NAudio.dll` not found | run `Install_NAudio.cmd`, then restart the editor |
| `NAudio.dll` copied by hand, still no playback | check that it is version 1.10 and unblock the file |
| OGG is silent, or `ffmpeg.exe` is asked for | add `ffmpeg.exe` as above and restart the editor |
| Nothing happens, or the console shows an error | see `Logs\Launcher.log` |
| The console window disappeared | normal, it hides once the editor is open |
| The editor offers to restore something on start | it was not closed normally; unsaved work is in `Recovery\unsaved.json`. After "Yes", save the chart yourself |
| Another UI language | drop-down at the top right, effective after a restart |
| Remove it completely | delete the editor folder; decoded temporary files are in `%LOCALAPPDATA%\DTXChartEditor` |
## Folders
| Path | Contents |
|---|---|
| top level | launcher `Start_Editor.cmd`, `Install_NAudio.cmd`, plus `README.md`, `LICENSE` |
| `App\` | main scripts: `DTXChartEditor.ps1`, `Start-Editor.ps1` |
| `Modules\` | helper modules (resource safety, playback engine, renderer, BPM diagnosis, NAudio installer) |
| `Tests\` | self-tests; `Verify_Editor.cmd` runs them all |
| `Docs\` | `BPM校正說明.md` (BPM calibration guide, Chinese), this file, `THIRD-PARTY-NOTICES.md` |
| `Lib\` | `NAudio.dll` goes here (downloaded, not committed) |
| `Logs\` | runtime logs (created on first run, not committed) |
| `_editor\` in a song folder | the editor's own small files: the save backup `<chart>.dtx.bak` (newest one only), marks, anchors, BGM cut lines, quick slots. DTXMania ignores it; deleting it does not change the chart |

## New in v0.9.2
- **🎚 Sound adjust** (top right, or right-click a sound in the left list → "🎚 Sound adjust…", which opens it with that sound chosen; the BGM is not listed; needs FFmpeg). **Volume** is the DTX volume setting (`#VOLUME`, 0–100) and does not touch the file. **Advanced**: pitch (±12 semitones), low / mid / high, gain (±12 dB, changes the file itself), **shorten the tail** (decay speed: the sound's own echo and ring die away faster without touching the hit; tail length: keep only the first N ms, then a smooth fade), and **reverb** (amount and length). Listen with "▶ Play adjusted", then **a.** save as a new sound with its own reference, **b.** the same and switch every Note of the original to it, or **c.** the same and switch only the Notes selected before opening the window. The original file stays unchanged unless you pick "⚠ Overwrite original" (cannot be undone). Slider settings can be saved and loaded as small preset files. When you save the chart, adjusted sounds that no Note uses any more are listed so you can tick the ones to delete (nothing is deleted unless you tick it).
- **🎮 Play in DTXMania**: plays the chart as it is now (unsaved edits included) in DTXMania's game screen from the current bar, with the game's own volume and display settings; DTXMania's settings are not changed. Choose `dtxmania.exe` once (stored in `DTXMania_Path.txt`); right-click the button to stop or choose again. The temporary file `._dtx_preview.dtx` in the chart folder is deleted when DTXMania closes, on the next preview or when the editor closes.
- **🥁 Import XML** (was "Import drums"): MusicXML (`.musicxml` / `.xml` / `.mxl`) from Moises, MuseScore, Guitar Pro and others.
- **Whole-bar copy / paste** (select mode, right-click) uses the bar under the mouse, highlighted while the menu is open. "📋 Copy / paste a bar range…" takes a source range and a target bar, several bars at once; exact positions (1/32, triplets) are kept and the BGM lane is not copied. Pasted Notes are no longer left selected, so a click right after the paste cannot drag them away.
- **Dragging a selection**: up / down moves only after one whole grid cell (less is a click); left / right moves into another drum lane after one whole lane width. The selection keeps its layout and stops at LC / CY; it never enters the BGM or accompaniment lanes. Notes that change lane become notes of that lane (open hi-hat dragged to SN becomes snare). One Ctrl+Z undoes it.
- **The current BGM** is marked in the left sound list with a yellow frame and a small "BGM" tag.
- **Tidier song folders**: one save backup only, `_editor\<chart>.dtx.bak`, overwritten on each save. Marks, anchors, BGM cut lines and quick slots are stored in `_editor\` too; files of older versions next to the chart are moved there when the chart is opened. Old `.previous_*.bak` files can be moved to the Recycle Bin with 📁 Project → "Clean up old .bak backups…".

## Earlier highlights
- **Tempo change markers**: a thin red line on the exact beat of every real BPM change, with the new BPM written under it; the red "!" next to the bar number still shows "beat: old → new" on hover. With 3 or more anchors, an orange "?" marks an anchor where the chart-to-BGM speed ratio changes abruptly (≥ 2 %) — a suspected tempo change. All of these stay visible **while playing** too (hover tooltips need a pause).
- **〰 Waveform = two lanes**: **BASS** (left) shows the BGM's low-end accents below 150 Hz (kick, bass; longer/brighter = stronger). **BPM** (right) is the song's tempo curve: red centre line = chart BPM, thin lines = ±2 %, orange + "?" = suspected tempo change, grey = unclear beat (breaks, fade-outs). Computed on 10 s windows, so a "?" is accurate to about ±5 s. Runs in the background (~1 s), cached per file; WAV works as is, OGG needs FFmpeg.
- **MusicXML import aligns the BGM start automatically**: the imported drum notes are matched against the drum hits of the drum stem in the chart folder (file name containing "drum", same length as the BGM) or of the BGM itself. You see the shift, the kick error before → after and a match score first; "Yes" places the BGM Note on the last 1/16 cell before the start and writes the rest to `#BGMADJUST` (never negative) as one separate Ctrl+Z step. When the match is weak, nothing changes and the BPM-diagnosis offer opens instead. The same alignment runs when you add or swap the BGM later while the chart already has drum notes (import first, BGM afterwards).
- **MusicXML import window does it all**: 📂 choose the MusicXML (the BPM box is filled with the score's tempo; with tempo changes only the first one is used and a warning is shown) → **🔊 Import sound files** (one or more files) or **📁 Import sound folder** (a whole folder, subfolders included) — the same functions as the left-side buttons; references are created and the lanes are matched → **♫ Add BGM** (same as the left-side button; if a BGM already exists you are asked whether to keep it) → **✔ Import XML into chart**. With a BGM, the BGM start is aligned right after the import. Closing the window without importing asks whether to keep or remove the BGM / sounds added there.
- **Import sound matching by whole words**: `tom_floor` → floor tom, `crash_left` → crash (no more "ft" inside "left"); drums and cymbals never swap, and separated stems / whole songs are never offered as a drum hit.
- **BPM diagnosis (🎯) starts with a plain "Conclusion"**: ① BGM start — "aligned (under 5 ms)", "move the BGM earlier / later by N ms" (press **Apply offset**, the value is filled in) or "no reliable position found"; it uses the same analysis as the automatic alignment. ② BPM — only a **high**-confidence result changes the chart BPM automatically (Ctrl+Z to undo); **medium** is a suggestion only; **low** or mismatched files give no suggestion. Without a BGM in the chart the window only asks you to add one first. `#BGMADJUST` is never negative: when the BGM must start earlier, the BGM Note is moved earlier instead. A BGM with the shift already baked in (`_adj55.wav`) is not counted twice.
- **New file / project folder (📁 Project)**: "＋ New" always starts with an empty file name, in the project folder if one is set, otherwise on the Desktop. Tick "Set as project" in the dialog that follows afterwards (or use the 📁 Project button) so that Open DTX, XML import and adding sounds / BGM start in that folder. The project can be cleared from the same button; the setting is stored in `ProjectFolder.txt`. The same window has a clickable **💬 Discord (DC)** link at the top right: ask questions there, and report bugs or suggestions (what you did, what you saw, ideally with the files from the Logs folder).
- **Saving**: overwriting the original asks one question only; the old file is kept as `_editor\<chart>.dtx.bak` and `#BGMADJUST` is kept as it is.
- **Console window**: the black console hides itself once the editor is open. If the editor is closed by force (closing the console, sign-out, shutdown), unsaved work is written to `Recovery\unsaved.json` and offered on the next start. After a language switch the editor reopens your chart.
- **✂ Audio trim**: every kind of audio trimming in one place; it always writes a new file.
  - **① Trim the current BGM** (only when the chart has a BGM): two pages, "Cut both ends / fades" and "Delete / repeat sections, volume curve" (0–150 %). The chart is adjusted too and Ctrl+Z restores it. The BGM must be aligned and the BPM correct first. Only the open DTX changes.
  - **② Trim any music**: no open DTX needed. Finds the BPM and the beats, marks tempo changes and drift, and the grid follows them; cut both ends, fade, delete, repeat and draw a volume curve.
  - **③ Trim a BGM without drums**: like ②, but the beats come from the full version of the same song, which you choose as well. The time difference of the two files is found automatically. The full song is neither cut nor exported.
  - After ② and ③ you can save only the audio, or **create a DTX file right away** with the edited audio, BPM, tempo changes and BGM position; the first downbeat is at bar 001. If the audio does not start on a bar line, a short silence is added in front of it.
  - Right-click the waveform to play from the mouse; again without moving = pause, once more = play from the same place. Beats per bar are even numbers (2–12); for a song in three choose 6.
  - The automatic grid can be at half or double speed or on the off-beat, so listen first and correct it with "BPM ×2 / ÷2" and "Adjust grid".
- **Anchors (`G`) snap to the nearest beat** (quarter note), both while playing and when stopped; edit the beat in the 📍 window for off-beat anchors.

## Reporting problems
Logs in `Logs\` help with bug reports, but **they can contain folder paths and file names from
your PC**. Check and redact them before attaching them to a public issue.

## Tests
Double-click `Tests\Verify_Editor.cmd`; every suite should report PASS.

## License
MIT License with an attribution requirement: the author name "一條海參" shown in the window must
stay visible and unchanged in every copy and derivative. See `../LICENSE`.
Third-party components (NAudio, FFmpeg) are described in `Docs/THIRD-PARTY-NOTICES.md`.
