# Native dependencies, packaging and licensing

Status 2026-12-08. **Project licence: GPL-2.0-or-later** for our code (user decision, 2026-12-08). Builds that include the analog receiver are GPL-2.0-only as a whole, because wifi-sdr is GPL-2.0-only.

## Development requirements (this Mac)

| Tool | Version verified | Used for |
|---|---|---|
| macOS | 27.2.1 (Apple Silicon, MacBook Air M2) | host |
| Xcode | 27.2 (27B52) | macOS runner build; supports deployment targets ≥ 12.0 |
| Flutter / Dart | 3.41.2 stable / 3.11.0 | app |
| Rust | 1.98.1 stable (rustup, `~/.cargo/bin`) | core |
| CocoaPods | Homebrew `pod` | Flutter macOS plugin integration (shared_preferences) |
| FFmpeg | Homebrew 9.1 (libavcodec 63.24.100) | **development-only** headers and dylibs |

**Rust crates:** none. `build.rs` invokes `xcrun clang` and `ar` directly. The crate uses std only.

**Dart packages** (direct): `flutter_riverpod` ^3.3.2 and `shared_preferences` ^2.5.6; dev: `flutter_lints`. Transitive versions are pinned in `apps/spectator/pubspec.lock`.

**Analog / HDZero build tools** (build-time only, nothing ships):
- cmake, ninja, pkgconf, xxd;
- `mipsel-linux-gnu-binutils`, which assembles wifi-sdr's on-chip program.

**Runtime dylib:** `libusb-1.0` (Homebrew). Not needed by a DJI-only build (`NOBAIR_SDR = 0`, see ADR-0003).

## Runtime requirements today (development builds)

- **What the app links.** The Runner links `libavcodec.63.dylib` and `libavutil.61.dylib` **by absolute Homebrew install name** (`/opt/homebrew/opt/ffmpeg/lib/...`). Those in turn pull in Homebrew x264, x265, dav1d, libvpx, openssl and others.
- **Consequence.** A development build only runs on a Mac with that Homebrew FFmpeg. **It must not be distributed.**
- **Overrides.** `FPV_FFMPEG_DIR` (build.rs) and `RustCore.local.xcconfig` (Xcode, gitignored) select another FFmpeg.

## Licensing

The licence inventory and the list of redistribution blockers live in [../third-party-licenses.md](../third-party-licenses.md). In short: development builds link Homebrew's GPL-3.0 FFmpeg and must not be redistributed. A release needs the minimal LGPL-2.1 FFmpeg below, a bundled libusb, and a review of the Realtek firmware that comes with devourer.

**FFmpeg (LGPL-2.1) obligations for a release:**
- Ship it as **dynamic** libraries inside the app bundle. This is the simplest way to meet the relinking requirement.
- Include the FFmpeg licence and notices, plus the exact source and configure line used.
- Never `--enable-gpl`, `--enable-version3` or `--enable-nonfree`. LGPL-3 cannot be combined with GPL-2.0-only code.

## Planned redistributable build (not implemented)

1. **Build script.** `scripts/build-ffmpeg-macos.sh` builds a pinned FFmpeg release from source, arm64 (optionally x86_64, lipo'd), with:
   ```
   ./configure --prefix=$OUT --install-name-dir='@rpath' --enable-shared --disable-static \
     --disable-everything --disable-programs --disable-doc --disable-network --disable-autodetect \
     --disable-avformat --disable-avdevice --disable-avfilter --disable-swscale --disable-swresample \
     --enable-videotoolbox --enable-decoder=h264 --enable-parser=h264 --enable-hwaccel=h264_videotoolbox
   ```
   - No `--enable-gpl`, `--enable-nonfree` or **`--enable-version3`**. `configure` must report "License: LGPL version 2.1 or later".
   - `--disable-autodetect` keeps OpenSSL, zlib, iconv and others out, so VideoToolbox must be enabled explicitly.
   - Nobair calls only libavcodec and libavutil (`rust/native/fpv_decoder.c`). It uses no swscale; the rare software fallback converts by hand.
   - Check: `otool -L` on both dylibs must show only system frameworks and libSystem.

   Only libavcodec and libavutil are needed. The expected size is a few MB. Downloading the source needs user approval.
2. **Bundling.** Copy both dylibs to `Nobair.app/Contents/Frameworks/` and set install names to `@rpath/...`, with the Runner rpath `@executable_path/../Frameworks`. Point `FPV_FFMPEG_DIR` at the build output.
3. **Notices.** Add a `LICENSES/` or "Acknowledgements" screen with the FFmpeg LGPL text and source offer.
4. **Signing and notarisation** come later (out of scope now). Bundled dylibs must be signed with the app.

**Windows (Phase 3):**
- The same configure approach with `--enable-d3d11va --enable-hwaccel=h264_d3d11va`.
- Build with MSVC or MSYS2 and ship DLLs next to the executable.
- `build.rs` needs a Windows branch (or the `cc` crate at that point).

## Permissions the app needs (macOS)

- **App Sandbox** stays on. Incoming UDP needs `com.apple.security.network.server`, which is in both `DebugProfile.entitlements` and `Release.entitlements`. That is a standard entitlement, not a bypass.
- **macOS Application Firewall.** If it is enabled, macOS may ask to "allow incoming network connections" the first time. The app never changes firewall or network settings itself.
