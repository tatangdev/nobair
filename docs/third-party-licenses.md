# Third-party licence inventory

Checked 2026-12-08 against the local repository, the pinned submodules, `pubspec.lock`, Homebrew metadata and `otool -L` on a release build of `Nobair.app`. For who did what, see [ACKNOWLEDGMENTS.md](../ACKNOWLEDGMENTS.md).

> These are technical findings, not legal advice. Items marked **review** need a qualified person before any public binary release.

## Summary

- **Nobair's own code** is GPL-2.0-or-later. Every tracked source file carries an SPDX header.
- **A build with the analog/HDZero receiver is a combined work under GPL-2.0-only.** That comes from wifi-sdr's GPL-2.0-only file headers and Realtek's "version 2" headers in devourer.
- **Today's development builds must not be redistributed.** They link Homebrew FFmpeg, which is GPL-3.0-or-later and incompatible with GPL-2.0-only, by absolute `/opt/homebrew` paths, and they don't bundle libusb.
- **No release has been made, and none should be made** until the blockers below are resolved.

## Components compiled into or linked by the app

| Component | Upstream and pin | Licence (as stated upstream) | Used for | Modified | Integration | Status |
|---|---|---|---|---|---|---|
| Nobair | this repo | GPL-2.0-or-later (`LICENSE`, SPDX headers) | everything else | n/a | n/a | OK |
| Kepyur | github.com/gilankpam/kepyur @ `bd401c4e` (tip of `main` when pinned) | GPL v2 text in `LICENSE`; README "GPL-2.0". The compiled files have no headers and no version qualifier (**review**) | analog/HDZero receiver: `native/dsp`, `native/dsp/hdz`, `native/radio` (4 files) | No | Submodule, static libraries via `native/sdr/CMakeLists.txt` | Notices to ship |
| wifi-sdr | github.com/gilankpam/wifi-sdr @ `7619defc` (branch `kepyur-base`). A fork of github.com/snokvist/wifi-sdr | `SPDX-License-Identifier: GPL-2.0-only` in every compiled file; README "GPL-2.0-only". **The repo has no LICENSE file** (**review**) | IQ capture core `wsdrcore`, plus on-chip MIPS programs assembled at build time | No | Kepyur's submodule, static | Notices to ship |
| devourer | github.com/snokvist/devourer @ `80f0284f` (branch `pr/band-change-antenna`). A fork of github.com/OpenIPC/devourer; it has diverged from OpenIPC `master` | GPL v2 text; README "GPL-2.0". Realtek headers say "version 2 of the GNU GPL". `src/Radiotap.c` is dual GPL-2 / BSD | Realtek USB Wi-Fi driver in userspace (only the 8822B/C/E code is compiled) | No | wifi-sdr's submodule, static | Notices to ship |
| Realtek firmware and PHY tables (inside devourer) | `hal/hal8822{b,c,e}_fw.c`, `hal/phydm/*` | **No licence stated** in our copy. They were extracted from public Realtek Linux driver trees (OpenHD/rtl88x2bu and others) | firmware the adapter needs to run | No | Compiled in as data arrays | **Blocker (review)** |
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
| Material Icons font (`MaterialIcons-Regular.otf`) | Apache-2.0 | Bundled, 23 icons used. Not listed in `NOTICES.Z` (**review**) |
| App icon | BSD-3-Clause | The default Flutter template icon |
| Text fonts | n/a | System fonts (SF, Menlo). None bundled |
| Test-only packages (`clock`, `fake_async`, `flutter_lints`, …) | Apache-2.0 / BSD / MIT | Not shipped |

The Rust core has no third-party crates. It uses `std` only, and `Cargo.lock` lists `fpv_core` alone.

## Not distributed (external)

- **Cosmostreamer:** runs on the user's Raspberry Pi. Nobair only receives its network stream. It appears to be a commercial product; no source or licence is published on its site, and none was needed.
- **Mornye:** architectural inspiration only, LGPL-3.0, no code used.

## Redistribution blockers (before any public binary)

1. **FFmpeg.** Replace Homebrew FFmpeg with the minimal LGPL-2.1-or-later build ([packaging.md](architecture/packaging.md)), bundled as dylibs. Ship its licence, the exact source and the configure line.
2. **libusb.** Bundle it as a relinkable dylib with its licence.
3. **Realtek firmware blobs (review).** Check whether they may be redistributed, under which terms, and what notice is needed. `linux-firmware`'s Realtek terms may apply. Also check whether shipping them inside a GPL-2.0 binary raises a corresponding-source question.
4. **Notices.** Ship GPL-2.0 and LGPL-2.1 texts, the notices of Kepyur, wifi-sdr and devourer, and Flutter's `NOTICES.Z`. The app's About page should link to them.
5. **Corresponding source.** Ship it for the whole combined work, with each binary or with a written offer. That covers this repo at the release commit, the three pinned submodules, and the build scripts (`native/sdr`, `rust/build.rs`, the Xcode configs).
6. **Signing (later).** Replacing an LGPL dylib breaks the code signature. Check that this still satisfies LGPL-2.1 relinking (**review**).

A **DJI-only build** (`NOBAIR_SDR = 0`) contains no Kepyur, wifi-sdr, devourer, Realtek firmware or libusb. With the minimal LGPL FFmpeg, it would avoid blockers 2 and 3. Its combined licence would follow our GPL-2.0-or-later code plus LGPL-2.1 FFmpeg (**review**).

## Questions for legal review

1. Realtek firmware and PHY tables compiled into the binary: redistribution rights and required notices (blocker 3).
2. wifi-sdr has SPDX headers but no LICENSE file. Is that a sufficient grant, and should upstream be asked to add one? Don't contact upstream without the owner's approval.
3. Kepyur and devourer state "GPL-2.0" without "only" or "or later". Does that matter for our notices? It doesn't affect compatibility.
4. Apache-2.0 parts on the Flutter side (`material_color_utilities`, the Material Icons font, engine components) inside a GPL-2.0-only combined work. Are they system-library-like, a mere aggregate, or a real incompatibility? Many GPL Flutter apps ship these, but that is not an answer.
5. Copyright lines for Kepyur and wifi-sdr, whose files name no holder.
6. LGPL relinking combined with code signing and notarisation.
