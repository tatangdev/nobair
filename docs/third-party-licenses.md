# Third-party licence inventory

Checked 2026-12-08 against the local repository, the pinned submodules, `pubspec.lock`, Homebrew metadata and `otool -L` on a release build of `Nobair.app`. For who did what, see [ACKNOWLEDGMENTS.md](../ACKNOWLEDGMENTS.md).

> These are technical findings, not legal advice. Items marked **review** need a qualified person before any public binary release.

## Summary

- **Nobair's own code** is GPL-2.0-or-later. Every tracked source file carries an SPDX header.
- **A build with the analog receiver is a combined work under GPL-2.0-only.** That comes from wifi-sdr's GPL-2.0-only file headers and Realtek's "version 2" headers in devourer.
- **Today's development builds must not be redistributed.** They link Homebrew FFmpeg, which is GPL-3.0-or-later and incompatible with GPL-2.0-only, by absolute `/opt/homebrew` paths, and they don't bundle libusb.
- **No release has been made, and none should be made** until the blockers below are resolved.

## Components compiled into or linked by the app

| Component | Upstream and pin | Licence (as stated upstream) | Used for | Modified | Integration | Status |
|---|---|---|---|---|---|---|
| Nobair | this repo | GPL-2.0-or-later (`LICENSE`, SPDX headers) | everything else | n/a | n/a | OK |
| Kepyur | github.com/gilankpam/kepyur @ `bd401c4e` (tip of `main` when pinned) | GPL v2 text in `LICENSE`; README "GPL-2.0". The compiled files have no headers and no version qualifier (**review**) | analog receiver: `native/dsp`, `native/radio` (3 files; `native/dsp/hdz` and `watch_hdz.cpp` not built since 2026-12-10, `KP_HDZ=0`) | No | Submodule, static libraries via `native/sdr/CMakeLists.txt` | Notices to ship |
| wifi-sdr | github.com/gilankpam/wifi-sdr @ `7619defc` (branch `kepyur-base`). A fork of github.com/snokvist/wifi-sdr | `SPDX-License-Identifier: GPL-2.0-only` in every compiled file; README "GPL-2.0-only". **The repo has no LICENSE file** (**review**) | IQ capture core `wsdrcore`, plus on-chip MIPS programs assembled at build time | No | Kepyur's submodule, static | Notices to ship |
| devourer | github.com/snokvist/devourer @ `80f0284f` (branch `pr/band-change-antenna`). A fork of github.com/OpenIPC/devourer; it has diverged from OpenIPC `master` | GPL v2 text; README "GPL-2.0". Realtek headers say "version 2 of the GNU GPL". `src/Radiotap.c` is dual GPL-2 / BSD | Realtek USB Wi-Fi driver in userspace (only the 8822B/C/E code is compiled) | No | wifi-sdr's submodule, static | Notices to ship |
| Realtek firmware and PHY tables (inside devourer) | 8822B, 8822C, 8822E. Details: [firmware-inventory.md](firmware-inventory.md) | No header in our copy. The 8822B blob is byte-identical to linux-firmware `rtw88/rtw8822b_fw.bin` (Realtek redistribution licence); 8822C/E have no identical linux-firmware file | adapter firmware (only 8822B is needed for the T4U v3) | No | Compiled in as data arrays | **Blocker (review)** |
| libusb | Homebrew 1.0.30 (dev). Kepyur's own libusb submodule is not used | LGPL-2.1-or-later | USB access for the analog receiver | No | Dylib, absolute Homebrew path | Must be bundled for release |
| FFmpeg (libavcodec, libavutil) | Homebrew 9.1 (dev) | Homebrew build: **GPL-3.0-or-later** (`--enable-gpl --enable-version3`, plus x264/x265 and OpenSSL) | H.264 parser and decoder, VideoToolbox | No | Dylibs, absolute Homebrew paths | **Blocker:** development only |
| FFmpeg's transitive Homebrew libraries | x264, x265 (GPL-2.0+), OpenSSL 4 (Apache-2.0), lame (LGPL-2.0+), mpg123 (LGPL-2.1), libvpx, opus, svt-av1 (BSD-3), dav1d (BSD-2), xz | as listed | not used by Nobair, pulled in by Homebrew's build | n/a | Dylibs | Disappear with the minimal build |

Our macOS build glue for Kepyur (`native/sdr/`, including `compat/`) is Nobair's own code (GPL-2.0-or-later).

## Flutter side

| Component | Licence | Notes |
|---|---|---|
| Flutter engine and framework 3.41.2 | BSD-3-Clause | The engine includes Apache-2.0 and other components (BoringSSL, abseil, …). Flutter generates `flutter_assets/NOTICES.Z` (about 1,600 notices) into the app. |
| `flutter_riverpod`, `riverpod`, `state_notifier` | MIT | |
| `shared_preferences` and its platform packages | BSD-3-Clause | The only CocoaPod besides Flutter itself |
| Other runtime Dart packages (`collection`, `meta`, `characters`, `vector_math`, …) | BSD-3-Clause | |
| `material_color_utilities` | Apache-2.0 | Used by the Material library at runtime (**review**, see below) |
| Material Icons font (`MaterialIcons-Regular.otf`) | CC-BY-4.0, per the licence file the Flutter SDK ships with it (`bin/cache/artifacts/material_fonts/MaterialIcons_LICENSE.txt`). Upstream google/material-design-icons states Apache-2.0 (**review** which applies) | Bundled, 23 icons used. Not listed in `NOTICES.Z`; needs its own attribution |
| App icon | BSD-3-Clause | The default Flutter template icon |
| Text fonts | n/a | System fonts (SF, Menlo). None bundled |
| Test-only packages (`clock`, `fake_async`, `flutter_lints`, …) | Apache-2.0 / BSD / MIT | Not shipped |

The Rust core has no third-party crates. It uses `std` only, and `Cargo.lock` lists `fpv_core` alone.

## Not distributed (external)

- **Cosmostreamer:** runs on the user's Raspberry Pi. Nobair only receives its network stream. It appears to be a commercial product; no source or licence is published on its site, and none was needed.
- **Mornye:** architectural inspiration only, LGPL-3.0, no code used.

## Two distribution profiles

No binary is distributed yet. The two build types have different requirements.

### DJI-only build (`NOBAIR_SDR = 0`), a possible first release candidate

- **Contains:**
  - Nobair (GPL-2.0-or-later);
  - FFmpeg, once replaced by the minimal LGPL-2.1-or-later build;
  - Flutter (BSD-3-Clause, with Apache-2.0 parts, see below);
  - Riverpod and shared_preferences;
  - the Material Icons font.
- **Does not contain:** Kepyur, wifi-sdr, devourer, any Realtek firmware or libusb. This is verified in the build: no Kepyur symbols, no libusb link.
- **Still needed:**
  1. the minimal LGPL FFmpeg, bundled as dylibs, with its licence, source and configure line;
  2. notices, including the GPL text, the LGPL text, Flutter's `NOTICES.Z` and the Material Icons licence;
  3. corresponding source for the release commit;
  4. a decision on the Apache-2.0 question below.

  Signing and notarisation come later.
- **Apache-2.0 in this build:** all GPL code in it is "or later", so the combined binary could be offered under **GPL-3.0**, which the FSF and Apache both describe as compatible with Apache-2.0. Recipients would then lose the GPLv2 option for that binary. This needs to be confirmed by review.

### Full build (with the analog receiver)

Everything above, plus:
1. **Realtek firmware** ([firmware-inventory.md](firmware-inventory.md)):
   - the terms for the 8822B blob;
   - leaving out the unneeded 8822C/E material (technically possible without upstream changes, not applied yet);
   - the right notices.
2. **libusb** bundled as a relinkable dylib, with its licence.
3. Notices for Kepyur, wifi-sdr and devourer, and corresponding source including all three pinned submodules.
4. **Apache-2.0 inside a GPL-2.0-only combined work.**
   - wifi-sdr (GPL-2.0-only headers) and the Realtek code in devourer ("version 2") rule out the GPL-3.0 route.
   - The engine's Apache-2.0 parts can't be replaced without a custom Flutter engine. This is the hardest open question, and it is a legal one.

## Apache-2.0 and the Flutter side

These are findings from 2026-12-08, not legal advice.

- **Compiled into the Dart snapshot (`App.framework`):**
  - `material_color_utilities` 0.13.0 (Apache-2.0). Confirmed present in the binary. It is used by `package:flutter/material`.
  - All other runtime Dart packages are BSD or MIT.
- **Bundled `FlutterMacOS.framework`:**
  - Its notices list Apache-2.0 components for every platform. Some are confirmed present in the macOS engine binary by string search: BoringSSL, abseil, perfetto, skia parts and wuffs.
  - libc++ is Apache-2.0 **with the LLVM exception**, which is designed to allow combination with GPLv2.
- **Authoritative statements:**
  - The FSF licence list says Apache-2.0 is "compatible with version 3 of the GNU GPL" but "not compatible with GPL version 2". The Apache Software Foundation says the same.
  - GPLv2's system-library exception excludes components that "accompany the executable". The Flutter frameworks ship inside the app, so that argument looks weak.
- **Comparable projects:** KDE Connect moved to GPL-3.0 for its Android app for this reason, and others did the same.
- **Options:**
  - **(a)** DJI-only under GPL-3.0, as above.
  - **(b)** For the full build:
    - a legal review;
    - asking wifi-sdr and devourer whether "or later" is possible (only an option; nobody has been contacted);
    - removing replaceable Apache parts (Material, the icon font). That alone can't remove the engine's.
  - **(c)** The system-library or aggregation arguments, which are weak.

## Questions for legal review

1. The Realtek firmware questions in [firmware-inventory.md](firmware-inventory.md#questions-for-legal-review).
2. wifi-sdr has SPDX headers but no LICENSE file. Is that a sufficient grant, and should upstream be asked to add one? Don't contact upstream without the owner's approval.
3. Kepyur and devourer state "GPL-2.0" without "only" or "or later". Does that matter for our notices? It doesn't affect compatibility.
4. Is the bundled `FlutterMacOS.framework`, with its Apache-2.0 parts, compatible with a GPL-2.0-only combined work under any reading? Does the LLVM exception fully cover libc++?
5. Can the DJI-only binary be labelled GPL-3.0 while the source stays GPL-2.0-or-later?
6. Which licence applies to the Material Icons font (CC-BY-4.0 per the Flutter SDK, Apache-2.0 per upstream), and what attribution must ship?
7. Copyright lines for Kepyur and wifi-sdr, whose files name no holder.
8. LGPL relinking combined with code signing and notarisation.
