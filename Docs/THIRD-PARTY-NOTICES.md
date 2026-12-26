# Third-party notices

This repository contains the editor's own source code (MIT, see `LICENSE`). The only
third-party file included is `Lib\NAudio.dll`; FFmpeg is not included.

## NAudio 1.10.0 (playback) — included
- File: `Lib\NAudio.dll`, NAudio 1.10.0, © Mark Heath 2020 & contributors, **unmodified**.
- Source: https://github.com/naudio/NAudio
- Taken from `lib/net35/NAudio.dll` of the official NuGet package NAudio 1.10.0
  (https://www.nuget.org/packages/NAudio/1.10.0).
  SHA256 of `NAudio.dll`: `BC4BACC3B8B28D898F1671B79F216CCA439F95EB60CD32D3E3ECAFBECAC42780`.
- License: Microsoft Public License (Ms-PL), the license of NAudio at version 1.10.0
  (https://github.com/naudio/NAudio/blob/v1.10.0/license.txt). The full text follows.
  The editor's MIT license does not apply to `NAudio.dll`.

### Microsoft Public License (Ms-PL)

This license governs use of the accompanying software. If you use the software, you accept this license. If you do not accept the license, do not use the software.

1. Definitions

The terms "reproduce," "reproduction," "derivative works," and "distribution" have the same meaning here as under U.S. copyright law.

A "contribution" is the original software, or any additions or changes to the software.

A "contributor" is any person that distributes its contribution under this license.

"Licensed patents" are a contributor's patent claims that read directly on its contribution.

2. Grant of Rights

(A) Copyright Grant- Subject to the terms of this license, including the license conditions and limitations in section 3, each contributor grants you a non-exclusive, worldwide, royalty-free copyright license to reproduce its contribution, prepare derivative works of its contribution, and distribute its contribution or any derivative works that you create.

(B) Patent Grant- Subject to the terms of this license, including the license conditions and limitations in section 3, each contributor grants you a non-exclusive, worldwide, royalty-free license under its licensed patents to make, have made, use, sell, offer for sale, import, and/or otherwise dispose of its contribution in the software or derivative works of the contribution in the software.

3. Conditions and Limitations

(A) No Trademark License- This license does not grant you rights to use any contributors' name, logo, or trademarks.

(B) If you bring a patent claim against any contributor over patents that you claim are infringed by the software, your patent license from such contributor to the software ends automatically.

(C) If you distribute any portion of the software, you must retain all copyright, patent, trademark, and attribution notices that are present in the software.

(D) If you distribute any portion of the software in source code form, you may do so only under this license by including a complete copy of this license with your distribution. If you distribute any portion of the software in compiled or object code form, you may only do so under a license that complies with this license.

(E) The software is licensed "as-is." You bear the risk of using it. The contributors give no express warranties, guarantees or conditions. You may have additional consumer rights under your local laws which this license cannot change. To the extent permitted under your local laws, the contributors exclude the implied warranties of merchantability, fitness for a particular purpose and non-infringement.

## FFmpeg (optional: OGG / XA / compressed WAV decoding, waveform, BPM diagnosis, OGG export, sound adjust)
- FFmpeg is **not bundled and not downloaded** by this project.
- FFmpeg is licensed under the LGPL or GPL depending on how it was built;
  see https://ffmpeg.org/legal.html. Users install it themselves and point the
  editor to `ffmpeg.exe` (the editor asks the first time it is needed).
- The editor only runs `ffmpeg.exe` as a separate program; it does not link to it.
