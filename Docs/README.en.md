# DTX Chart Editor v0.9.5

[繁體中文](../README.md)

A drum chart (DTX) editor for DTXMania (4.19 / NX), written in Windows PowerShell 5.1 + WPF
(Windows 10/11). **BETA: always edit a copy of your chart.**

No internet connection required.

Author: **一條海參** (the author mark in the main window must be kept, see `LICENSE`). Made with the help of Claude (Anthropic's AI).

*The screenshots show the Traditional Chinese interface. The editor can also be switched to English.*

<img width="1905" height="973" alt="Main window: sound list on the left, the 10-lane drum chart in the middle, sound adjust and WAV references on the right" src="https://github.com/user-attachments/assets/5a9aa8cf-5ff4-4965-9dd6-0ac007e4ddcb" />

<br>

**New in v0.9.5**: RD (ride) has its own lane, and one button switches the view between CY / RD merged (9 lanes) and split (10 lanes).

<img width="122" height="241" alt="The Merge CY+RD button above the CY and RD lanes" src="https://github.com/user-attachments/assets/674d076a-e609-4df2-a716-424037e0d2b8" />

<br>

🎚 Sound adjust can dock next to the chart. 〰 The waveform now shows the low band and can come from the BGM, any audio file or the bass part of a MusicXML; an audio file can play along as a reference track (it has its own mute and is never saved into the chart).

<img width="1173" height="523" alt="Waveform lane and the waveform source menu: reference track, low band / full waveform" src="https://github.com/user-attachments/assets/d7d3352d-fa98-474f-a465-d22ed88cbec3" />

<br>

📤 MusicXML export (Readable or Exact); 🎮 preview in DTXMania 4.19 or NX; automatic backup and recovery after a crash; preview files are cleaned up automatically; faster opening and undo; the toolbar and title bar no longer overlap in narrow windows.

<img width="592" height="568" alt="Export XML window: Readable / Exact mode and the instrument for each cymbal" src="https://github.com/user-attachments/assets/0198f6a9-e945-4170-9f2f-5c967c277482" />

<br>

## Features

### 🌐 Four interface languages

繁體中文, English, 日本語 and 한국어.

<img width="412" height="150" alt="Language drop-down at the top right" src="images/language.jpg" />

<br>

### 🥁 MusicXML import and export

Saves most of the work of building a chart from scratch, and makes it quick to share a finished chart with others.

<img width="616" height="675" alt="Import XML window: lane and sound for each drum" src="images/musicxml-import.jpg" />

<br>

### ✂ Built-in audio trim

Cut both ends, fade in and out, delete or repeat sections. It saves a new file and leaves the original alone.

<img width="1062" height="560" alt="Audio trim window: waveform, bar grid and end marker" src="images/audio-trim.jpg" />

<br>

### 🎚 Built-in sound adjust

Less need to open other software. Adjust volume, pitch, tone, tail and reverb.

<img width="1113" height="579" alt="Sound adjust panel: pitch and tone, shorten the tail, add reverb" src="images/sound-adjust.jpg" />

<br>

### 🎯 BPM and chart alignment

Helps when an imported drum chart does not line up with the music.

<img width="834" height="673" alt="BPM diagnosis window: BGM start, offset and the correct BPM tag" src="images/bpm-check.jpg" />

<br>

### 🖱 Box select

Move, copy and paste notes in bulk, change their sounds, or trim the song right on the chart.

<img width="907" height="424" alt="Right-click menu in box-select mode: copy, change sounds, start and end markers" src="images/box-select.jpg" />

<br>

### ⌨ Place shortcuts

Set up shortcut keys and change sounds without clicking back and forth.

<img width="313" height="391" alt="Place shortcuts panel: sounds on the keys Q W E R T A S D F" src="images/quick-slots.jpg" />

<br>

### 🎮 Play in DTXMania

Play the current chart in DTXMania 4.19 or NX without saving first.

<img width="410" height="144" alt="Menu for choosing DTXMania or DTXMania NX" src="images/dtxmania-preview.jpg" />

<br>

## How to use

**Your first chart, in short:**

1. Press "＋ New" and choose a place and a file name.
2. Add the music with "♫ Add BGM", then import your drum sounds.
3. Place Notes: click the grid yourself, or import an existing drum score with "🥁 Ex/Import XML".
4. Press `F3` to play and check the timing. If it is off, use "🎯 BPM diagnosis".
5. Save, then preview with "🎮 Play in DTXMania".

**Common keys**

| Key | Action |
|---|---|
| left / right click | place / delete a Note (place mode) |
| `F1` / `F2` | place mode / box-select mode |
| `F3` | play / pause |
| `Ctrl+Z` / `Ctrl+Y` | undo / redo |
| `Q W E R T A S D F` | switch to the sound of a place shortcut |
| mouse wheel | scroll the chart (`Shift` slower, `Ctrl` faster) |

### Details

Click a title to open it.

<details>
<summary><b>Editing and saving</b></summary>

<br>

- **Whole-bar copy / paste** (select mode, right-click): every bar item in the menu uses the highlighted bar under the mouse (its number is shown at the top left of the highlight, the same as the number in the grid). "📋 Copy / paste a bar range…" has a Source and a Paste to section and shows the result as you type; a longer target repeats the source, a shorter one takes only the first bars. Exact positions (1/32, triplets) are kept and the BGM lane is not copied. If a paste would change nothing, you are told so and no undo step is added. Pasted Notes are not left selected, so a click right after the paste cannot drag them away.
- **Dragging a selection**: up / down moves only after one whole grid cell (less is a click); left / right moves into another drum lane after one whole lane width. The selection keeps its layout and stops at LC / RD; it never enters the BGM or accompaniment lanes. Notes that change lane become notes of that lane (open hi-hat dragged to SN becomes snare). One Ctrl+Z undoes it.
- **Saving**: overwriting the original asks one question only; the old file is kept as `_editor\<chart>.dtx.bak` and `#BGMADJUST` is kept as it is.
- **The current BGM** is marked in the left sound list with a yellow frame and a small "BGM" tag.
- **Tidier song folders**: one save backup only, `_editor\<chart>.dtx.bak`, overwritten on each save. Marks, anchors, BGM cut lines and quick slots are stored in `_editor\` too; files of older versions next to the chart are moved there when the chart is opened. Old `.previous_*.bak` files can be moved to the Recycle Bin with 📁 Project → "Clean up old .bak backups…".

</details>

<details>
<summary><b>Drum lanes, RD and the CY / RD switch</b></summary>

<br>

- **RD (ride) lane and the CY / RD switch**: there are 10 drum lanes now, as in DTXMania NX: LC, HH, LP, SN, BD, HT, MT, FT, CY and **RD** (channel 19, right of CY), plus the BGM and accompaniment lanes. Placing a note in RD writes channel 19; the DTX format is unchanged and older charts open as before. A button above the "Hlight" buttons of CY and RD switches the view: **"Merge CY+RD"** draws both in one lane (the 9-lane DTXMania layout), **"Split"** shows two lanes (the 10-lane NX layout, default). **It only changes the view**: note channels, Ctrl+Z history, the unsaved mark and the saved file stay the same. In the merged lane RD notes are green; a CY and an RD note at the same place are drawn side by side and can be clicked and deleted separately; new notes in that lane are CY (16), and a quick slot set to RD still places RD. Not while playing. The choice is kept in `LaneLayout.txt`. Right-click a sound in the left list to move all of its notes between CY and RD.
- **Wider, centred lanes** (up to 57 px) when the window has room; on narrow windows (1280 / 1366 / 1536) the lanes shrink a little so the quick-slot panel stays visible. The toolbar and the title bar wrap to two rows instead of overlapping, so "💾 Save as" is never hidden.

</details>

<details>
<summary><b>New file and project folder (📁 Project)</b></summary>

<br>

- **New file / project folder (📁 Project)**: "＋ New" always starts with an empty file name, in the project folder if one is set, otherwise on the Desktop. Tick "Set as project" in the dialog that follows afterwards (or use the 📁 Project button) so that Open DTX, XML import and adding sounds / BGM start in that folder. The project can be cleared from the same button; the setting is stored in `ProjectFolder.txt`. The same window has a clickable **💬 Discord (DC)** link at the top right: ask questions there, and report bugs or suggestions (what you did, what you saw, ideally with the files from the Logs folder).

</details>

<details>
<summary><b>🥁 Ex/Import XML (MusicXML)</b></summary>

<br>

- **🥁 Ex/Import XML**: the button opens a menu with import and **📤 Export XML…**, which saves the chart as a MusicXML drum score for MuseScore and other score programs. **Readable** (recommended) snaps to 1/32 and triplets (1/12, 1/24, 1/48); **Exact** keeps every note where it is and uses other tuplets (e.g. quintuplets) when needed. An exact XML exported by this editor imports back to the same positions and lanes. The chart itself is not changed.
- **🥁 Import XML** (was "Import drums"): MusicXML (`.musicxml` / `.xml` / `.mxl`) from Moises, MuseScore, Guitar Pro and others.
- **MusicXML import window does it all**: 📂 choose the MusicXML (the BPM box is filled with the score's tempo; with tempo changes only the first one is used and a warning is shown) → **🔊 Import sound files** (one or more files) or **📁 Import sound folder** (a whole folder, subfolders included) — the same functions as the left-side buttons; references are created and the lanes are matched → **♫ Add BGM** (same as the left-side button; if a BGM already exists you are asked whether to keep it) → **✔ Import XML into chart**. With a BGM, the BGM start is aligned right after the import. Closing the window without importing asks whether to keep or remove the BGM / sounds added there.
- **Import sound matching by whole words**: `tom_floor` → floor tom, `crash_left` → crash (no more "ft" inside "left"); drums and cymbals never swap, and separated stems / whole songs are never offered as a drum hit.
- **MusicXML import aligns the BGM start automatically**: the imported drum notes are matched against the drum hits of the drum stem in the chart folder (file name containing "drum", same length as the BGM) or of the BGM itself. You see the shift, the kick error before → after and a match score first; "Yes" places the BGM Note on the last 1/16 cell before the start and writes the rest to `#BGMADJUST` (never negative) as one separate Ctrl+Z step. When the match is weak, nothing changes and the BPM-diagnosis offer opens instead. The same alignment runs when you add or swap the BGM later while the chart already has drum notes (import first, BGM afterwards).

</details>

<details>
<summary><b>🎯 BPM diagnosis, anchors and tempo changes</b></summary>

<br>

- **BPM diagnosis (🎯) starts with a plain "Conclusion"**: ① BGM start — "aligned (under 5 ms)", "move the BGM earlier / later by N ms" (press **Apply offset**, the value is filled in) or "no reliable position found"; it uses the same analysis as the automatic alignment. ② BPM — only a **high**-confidence result changes the chart BPM automatically (Ctrl+Z to undo); **medium** is a suggestion only; **low** or mismatched files give no suggestion. Without a BGM in the chart the window only asks you to add one first. `#BGMADJUST` is never negative: when the BGM must start earlier, the BGM Note is moved earlier instead. A BGM with the shift already baked in (`_adj55.wav`) is not counted twice.
- **Anchors (`G`) snap to the nearest beat** (quarter note), both while playing and when stopped; edit the beat in the 📍 window for off-beat anchors.
- **Tempo change markers**: a thin red line on the exact beat of every real BPM change, with the new BPM written under it; the red "!" next to the bar number still shows "beat: old → new" on hover. With 3 or more anchors, an orange "?" marks an anchor where the chart-to-BGM speed ratio changes abruptly (≥ 2 %) — a suspected tempo change. All of these stay visible **while playing** too (hover tooltips need a pause).

</details>

<details>
<summary><b>〰 Waveform and reference track</b></summary>

<br>

- **〰 Waveform from the low band** (about 30–200 Hz: kick and bass), so every beat is easy to see; the **▾** next to 〰 switches to "full" or "low band + full".
- **Choose what the waveform shows** (▾ next to 〰, or right-click 〰): the **BGM** (default), **any audio file** (a drum stem, the full song; WAV, MP3, OGG, FLAC, M4A…) or the bass part of a **MusicXML** (one bar per note, low on the left; drawn only, no notes are added). An audio file can be imported as a **reference track** that plays along with the chart **in the editor only**: saving, Save as, automatic backups, XML export and the DTXMania preview never include it and never copy the file, and the game never plays it (it is not the accompaniment lane, channel 66). "Alignment and volume…" sets the offset, **aligns it to the BGM automatically** (it asks first, and only when one position clearly fits best), and sets the reference and BGM volume; `Alt`+drag on the waveform moves it too. A **"Ref mute"** box appears on the toolbar while a reference track is loaded and works during playback. "Set this file as the BGM…" swaps it in only when you ask (WAV or OGG, confirmed, Ctrl+Z works). Settings per chart are kept in `WaveformRefs.txt`.
- **〰 Waveform = two lanes**: the waveform (left, see above) and **BPM** (right), which is the song's tempo curve: red centre line = chart BPM, thin lines = ±2 %, orange + "?" = suspected tempo change, grey = unclear beat (breaks, fade-outs). Computed on 10 s windows, so a "?" is accurate to about ±5 s. Runs in the background (~1 s), cached per file; WAV works as is, OGG needs FFmpeg.

</details>

<details>
<summary><b>✂ Audio trim</b></summary>

<br>

- **✂ Audio trim**: every kind of audio trimming in one place; it always writes a new file.
  - **① Trim the current BGM** (only when the chart has a BGM): two pages, "Cut both ends / fades" and "Delete / repeat sections, volume curve" (0–150 %). The chart is adjusted too and Ctrl+Z restores it. The BGM must be aligned and the BPM correct first. Only the open DTX changes.
  - **② Trim any music**: no open DTX needed. Finds the BPM and the beats, marks tempo changes and drift, and the grid follows them; cut both ends, fade, delete, repeat and draw a volume curve.
  - **③ Trim a BGM without drums**: like ②, but the beats come from the full version of the same song, which you choose as well. The time difference of the two files is found automatically. The full song is neither cut nor exported.
  - After ② and ③ you can save only the audio, or **create a DTX file right away** with the edited audio, BPM, tempo changes and BGM position; the first downbeat is at bar 001. If the audio does not start on a bar line, a short silence is added in front of it.
  - **💾 Save part…** (①②③): saves the selected range as a new audio file, as it sounds now (with cuts, repeats and the volume curve, without the start / end lines and fades). The original file, the chart and your edits in the window stay as they are, so you can select and save the next part right away.
  - Right-click the waveform to play from the mouse; again without moving = pause, once more = play from the same place. Beats per bar are even numbers (2–12); for a song in three choose 6.
  - The automatic grid can be at half or double speed or on the off-beat, so listen first and correct it with "BPM ×2 / ÷2" and "Adjust grid".

</details>

<details>
<summary><b>🎚 Sound adjust</b></summary>

<br>

- **🎚 Sound adjust** (top right, or right-click a sound in the left list → "🎚 Sound adjust…", which opens it with that sound chosen; the BGM is not listed; needs FFmpeg). **Volume** is the DTX volume setting (`#VOLUME`, 0–100) and does not touch the file. **Advanced**: pitch (±12 semitones), low / mid / high, gain (±12 dB, changes the file itself; peaks are limited automatically so it does not distort), **shorten the tail** (decay speed: the sound's own echo and ring die away faster while the first ~60 ms after the loudest point stay untouched; tail length: keep only the first N ms, then a smooth fade), and **reverb** (amount and length; added on top, the original stays as loud as before). Listen with "▶ Play adjusted", then **a.** save as a new sound with its own reference, **b.** the same and switch every Note of the original to it, or **c.** the same and switch only the Notes selected before opening the window. The original file stays unchanged unless you pick "⚠ Overwrite original" (cannot be undone). Slider settings can be saved and loaded as small preset files. When you save the chart, adjusted sounds that no Note uses any more are listed so you can tick the ones to delete (nothing is deleted unless you tick it).
- **🎚 Sound adjust docks** in the free space right of the chart; on a narrow window it opens as a separate window.

</details>

<details>
<summary><b>🎮 Play in DTXMania</b></summary>

<br>

- **🎮 Play in DTXMania**: plays the chart as it is now (unsaved edits included) in DTXMania's game screen from the current bar, with the game's own volume and display settings; DTXMania's settings are not changed. Choose `dtxmania.exe` once (stored in `DTXMania_Path.txt`); right-click the button to stop or choose again. The temporary file `._dtx_preview.dtx` in the chart folder is deleted when DTXMania closes, on the next preview or when the editor closes.
- **🎮 Preview in DTXMania 4.19 or DTXMania NX**: the **▾** next to 🎮 (or right-click) lists the preview programs; switch, add or change one, or stop the preview. NX installed in `%APPDATA%\DTXManiaNX` is listed automatically; other programs are kept in `DTXMania_Programs.txt`. NX reloads the chart in the same preview window; an NX you started yourself is never closed without asking.

</details>

<details>
<summary><b>Automatic backup and temporary files</b></summary>

<br>

- **Automatic backup**: every 3 minutes while there are changes (later while dragging or while a dialog is open), stored in `%LOCALAPPDATA%\DTXChartEditor\AutoBackup`; **the .dtx is never overwritten**. 10 backups per chart, deleted after 30 days; new charts that were never saved are backed up too. After a forced close or a power cut the editor asks "Restore backup / No thanks / Later" and shows the chart, time and note count; a restored chart is unsaved until you save it. Put `AutoBackup.txt` with a number of minutes next to the editor to change the interval (`0` = off).
- **Temporary files are cleaned up**: preview files of Sound adjust are deleted on close; on start, files in `PreviewCache` unused for 7 days are removed in the background, oldest first when it grows over 500 MB. Only the editor's own files are touched.

</details>

<details>
<summary><b>Console window, speed and freezes</b></summary>

<br>

- **Console window**: the black console hides itself once the editor is open. If the editor is closed by force (closing the console, sign-out, shutdown), unsaved work is written to `Recovery\unsaved.json` and offered on the next start. After a language switch the editor reopens your chart.
- **Faster**: Ctrl+Z / Ctrl+Y no longer rebuild the sound list when the sounds did not change (about 5.6 s → 0.4 s on a large chart); opening charts is quicker too.
- **Dialogs and freezes**: every open / save / folder dialog belongs to the editor window (a minimised editor is restored first), so it cannot end up behind other windows or on another screen. If the editor stops responding for 5 s, or a dialog keeps it locked for 15 s, the operation and the window positions are written to `Logs\UiWatch.log`.
- **Small fixes**: pressing Play after the end of the chart shows a status-bar hint instead of an error window; overwriting a read-only or locked sound file explains why and leaves the file unchanged.

</details>

<details>
<summary><b>Folders</b></summary>

<br>

| Path | Contents |
|---|---|
| top level | launcher `Start_Editor.cmd`, plus `README.md`, `LICENSE` |
| `App\` | main scripts: `DTXChartEditor.ps1`, `Start-Editor.ps1` |
| `Modules\` | helper modules (resource safety, playback engine, renderer, BPM diagnosis, arrange, UI watchdog, module check) |
| `Docs\` | `BPM校正說明.md` (BPM calibration guide, Chinese), this file, `THIRD-PARTY-NOTICES.md` |
| `Lib\` | `NAudio.dll` (NAudio 1.10.0, included, unmodified) |
| `Logs\` | runtime logs (created on first run, not committed); `UiWatch.log` is only written when the editor gets stuck |
| personal settings at the top level | created when used: `UiLanguage.txt`, `FFmpeg_Path.txt`, `DTXMania_Path.txt`, `DTXMania_Programs.txt`, `ProjectFolder.txt`, `SoundPanel.txt`, `Waveform.txt`, `WaveformRefs.txt`, `LaneLayout.txt`, `BGM_BPM_Tags.txt`. They only make sense on your PC; leave them out when you pass the editor on |
| `%LOCALAPPDATA%\DTXChartEditor\` | decoded temporary files (`PreviewCache`, cleaned up automatically) and automatic backups (`AutoBackup`) |
| `_editor\` in a song folder | the editor's own small files: the save backup `<chart>.dtx.bak` (newest one only), marks, anchors, BGM cut lines, quick slots. DTXMania ignores it; deleting it does not change the chart |

</details>

## Download

### [⬇ Download DTX Chart Editor v0.9.5 from GitHub Releases](https://github.com/Alvinfang3333/DTX-chart-editor/releases)

Take `DTXChartEditor-v0.9.5.zip`. It is free.

## Installation

1. Download `DTXChartEditor-v0.9.5.zip` from [Releases](https://github.com/Alvinfang3333/DTX-chart-editor/releases).
2. **Unblock it**: right-click the ZIP → Properties → tick "Unblock" → OK. Skip this if the option is not there.
3. Extract into a **new folder**. Do not overwrite an older version and do not run it from inside the ZIP.
4. Double-click `Start_Editor.cmd`. The black console hides itself once the editor is open.
5. For OGG or MP3, add `ffmpeg.exe` as described below.

### What you need

| Item | Needed? | Notes |
|---|---|---|
| Windows 10 / 11 | required | macOS and Linux are not supported |
| Windows PowerShell 5.1, .NET Framework 4.x | required | built into Windows 10 / 11, **nothing to install**. PowerShell 7 does not replace 5.1; both can be installed |
| **NAudio 1.10** | for playback, **included in the ZIP** | it is `Lib\NAudio.dll`; nothing to download, see below |
| **FFmpeg (`ffmpeg.exe`)** | for OGG / MP3 and others and for "🎚 Sound adjust", **download it yourself** | not included and never downloaded automatically, see below |
| DTXMania 4.19 or DTXMania NX | optional | only for the "🎮 Play in DTXMania" preview or to play the chart in the game |

- **No** administrator rights and **no** PowerShell modules or plug-ins are needed.
- Use a folder you can write to (Desktop, Documents), **not `C:\Program Files`**: settings and logs are stored in the editor's own folder.

### NAudio (playback)
- The ZIP includes NAudio 1.10.0 as `Lib\NAudio.dll` (the unmodified file from `lib\net35` of the official NuGet package). Nothing to install, and the editor never downloads it. Licence: `Docs\THIRD-PARTY-NOTICES.md`.
- If it is missing, extract the downloaded ZIP again, completely, into a new folder. **Only version 1.10 works.**
- Without NAudio you can still edit and save, but not play the chart; "✂ Audio trim" needs it too.

### FFmpeg (OGG, MP3)
1. Go to https://ffmpeg.org/download.html and follow a Windows link. If you have DTXMania Toolbox, its `ffmpeg.exe` works too.
2. Put `ffmpeg.exe` in the top level of the editor folder, next to `Start_Editor.cmd`.

It can also stay elsewhere: the editor asks for `ffmpeg.exe` the first time it is needed and remembers the place in `FFmpeg_Path.txt`; a copy in your PATH is found too.

| Without FFmpeg | |
|---|---|
| works | editing, saving, preview and playback of plain WAV, waveform and trimming of WAV (WAV output only) |
| does not work | preview / playback of OGG, XA and compressed WAV, trimming OGG / MP3, OGG output, BPM diagnosis, automatic BPM when adding a BGM, 🎚 Sound adjust |

<details>
<summary><b>Windows shows a warning? (permissions and security)</b></summary>

<br>

The files are not digitally signed, so Windows may show a warning. Everything is readable source code; check it before you run it if you like.

- **"Windows protected your PC" (SmartScreen)**: More info → Run anyway.
- **"The publisher could not be verified"**: make sure the file comes from this project, then choose Run.
- **Already extracted without unblocking?** Open PowerShell in the editor folder and run this line (it only affects this folder):

```powershell
Get-ChildItem -Recurse | Unblock-File
```

- **Do not change the PowerShell execution policy**: the `.cmd` files already start with `-ExecutionPolicy Bypass`, which counts for that one run and changes no system setting. Please do not set the system to `Unrestricted` for this editor.
- **Company or school PCs** that restrict PowerShell by Group Policy cannot run it; ask the administrator. `Get-ExecutionPolicy -List` shows it: `MachinePolicy` or `UserPolicy` is not `Undefined`.
- **Network**: the editor itself never goes online and downloads nothing. The 💬 DC link opens in your browser.

</details>

## Virus scan

- Every released ZIP is scanned on VirusTotal; the scan report and the SHA256 are on the [release page](https://github.com/Alvinfang3333/DTX-chart-editor/releases). An earlier v0.9.5 build on 2026-12-27 was flagged by 1 of 64 antivirus engines (Huorong), which we consider a false positive.
- Everything is readable source code; the only binary is the official NAudio file.
- The editor itself never goes online and needs no administrator rights.

<details>
<summary><b>Why is it flagged, and how can I check it myself?</b></summary>

<br>

Some antivirus products (for example Huorong, with the label `TrojanDownloader/PS.Netloader`) may flag this editor as suspicious. Here is our assessment and how you can check it yourself.

**Likely reason (our assessment)**
- `Start_Editor.cmd` starts PowerShell with `-ExecutionPolicy Bypass` and hides the black console window once the editor is open, and at start the program compiles and loads the C# source files (`.cs`) in `Modules\` on your PC. Malicious scripts often use the same techniques, and heuristic detection judges by how code looks, not by what it actually does.
- Why `Bypass` is used: Windows blocks scripts downloaded from the internet by default. `Bypass` applies only to this one start and does not change any system setting.

**What the program is**
- Everything is PowerShell and C# source code in plain text files that you can open and read.
- The only binary is `Lib\NAudio.dll`: the official NAudio 1.10.0 file, unmodified, SHA256 `BC4BACC3B8B28D898F1671B79F216CCA439F95EB60CD32D3E3ECAFBECAC42780`; compare it with `lib\net35\NAudio.dll` in the official NuGet package NAudio 1.10.0 (licence: `Docs\THIRD-PARTY-NOTICES.md`).

**What it does not do**
- It downloads and uploads nothing; there is no networking code, and reading MusicXML never fetches external addresses. The "💬 DC" button only opens the Discord page in your browser.
- It needs no administrator rights, changes no registry settings, adds nothing to start-up and records no keystrokes.
- It only writes to: its own folder (settings, `Logs\`, `Recovery\`), the folder of the chart you open (DTX, `set.def`, `_editor\`), `%LOCALAPPDATA%\DTXChartEditor` (preview cache and automatic backups), and the system temp folder while FFmpeg converts audio. The only programs it starts are the `ffmpeg.exe` and DTXMania you choose, and PowerShell itself when restarting after a language change.

**How to check it yourself**
- Download only from this project's GitHub release page.
- Compare the SHA256: open PowerShell in the folder with the ZIP and run `Get-FileHash .\DTXChartEditor-v0.9.5.zip`; the result must match the one on the release page.
- You can scan the ZIP on VirusTotal, or read the source code.
- If you are still not comfortable, do not run it. Please do not turn off your antivirus or add exclusions for this editor.

</details>

## Troubleshooting

| Problem | What to do |
|---|---|
| No playback, `NAudio.dll` not found | extract the downloaded ZIP again, completely, into a new folder and start the editor |
| `NAudio.dll` is there, still no playback | check that it is version 1.10; unblock the ZIP before extracting |
| OGG is silent, or `ffmpeg.exe` is asked for | add `ffmpeg.exe` as above and restart the editor |
| Nothing happens, or the console shows an error | see `Logs\Launcher.log` |
| The console window disappeared | normal, it hides once the editor is open |
| The editor offers to restore something on start | it was not closed normally; unsaved work is in `Recovery\unsaved.json`. After "Yes", save the chart yourself |
| "Automatic backup: restore unsaved changes" on start | the editor was closed by force or lost power and there is a backup newer than the chart. "Restore backup" opens that chart with the backup (nothing is written to the DTX until you save); "No thanks" stops asking; "Later" asks next time |
| The editor does not react at all | press `Alt+Tab` to look for a hidden small window (an open / save dialog). When reporting it, attach `Logs\UiWatch.log`: it records what the editor was doing when it got stuck |
| Another UI language | drop-down at the top right, effective after a restart |
| Remove it completely | delete the editor folder; decoded temporary files and automatic backups are in `%LOCALAPPDATA%\DTXChartEditor` |

## Reporting problems

Logs in `Logs\` help with bug reports, but **they can contain folder paths and file names from
your PC**. Check and redact them before attaching them to a public issue.

## License

MIT License with an attribution requirement: the author name "一條海參" shown in the window must
stay visible and unchanged in every copy and derivative. See `../LICENSE`.
Third-party components (NAudio, FFmpeg) are described in `Docs/THIRD-PARTY-NOTICES.md`.
