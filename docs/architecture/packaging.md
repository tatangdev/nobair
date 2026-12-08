# Native dependencies, packaging and licensing

Status 2026-12-08. **Nothing here is a final project license decision.** That decision is the user's.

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

## Runtime requirements today (development builds)

- **What the app links.** The Runner links `libavcodec.63.dylib` and `libavutil.61.dylib` **by absolute Homebrew install name** (`/opt/homebrew/opt/ffmpeg/lib/...`). Those in turn pull in Homebrew x264, x265, dav1d, libvpx, openssl and others.
- **Consequence.** A development build only runs on a Mac with that Homebrew FFmpeg. **It must not be distributed.**
- **Overrides.** `FPV_FFMPEG_DIR` (build.rs) and `RustCore.local.xcconfig` (Xcode, gitignored) select another FFmpeg.

## Licensing facts

| Component | License | Note |
|---|---|---|
| Homebrew FFmpeg 9.1 | **GPL-3.0** (`--enable-gpl --enable-version3`, links x264/x265) | Never ship this build. |
| A minimal FFmpeg build, configured without `--enable-gpl` and without `--enable-nonfree` | LGPL-2.1+ (or LGPL-3.0 with `--enable-version3`) | Intended shipping configuration. |
| Flutter engine/framework | BSD-3-Clause | |
| flutter_riverpod / riverpod | MIT | |
| shared_preferences (+ platform packages) | BSD-3-Clause | |
| Mornye (architectural reference only) | LGPL-3.0 | **No code copied.** |
| media_kit / libmpv-darwin-build (evaluated, not used) | MIT scripts; LGPL/GPL binaries by flavor | Not a dependency. |

**LGPL implications to decide later:**
- Ship FFmpeg as **dynamic** libraries inside the app bundle. This is the simplest way to meet LGPL relinking.
- Include the FFmpeg license and notices, plus the exact source and configure line used.
- Static linking would add relinking obligations.
- These obligations apply whatever the final project license is.

## Planned shipping build (not implemented in Phase 2A)

1. **Build script.** `scripts/build-ffmpeg-macos.sh` builds a pinned FFmpeg release from source, arm64 (optionally x86_64, lipo'd), with:
   - `--disable-everything --disable-programs --disable-doc --disable-network --disable-autodetect`
   - `--enable-decoder=h264 --enable-parser=h264 --enable-hwaccel=h264_videotoolbox`
   - `--enable-videotoolbox --enable-shared --disable-static`
   - no GPL and no nonfree.

   Only libavcodec and libavutil are needed. The expected size is a few MB. Downloading the source needs user approval.
2. **Bundling.** Copy both dylibs to `fpv_spectator.app/Contents/Frameworks/` and set install names to `@rpath/...`, with the Runner rpath `@executable_path/../Frameworks`. Point `FPV_FFMPEG_DIR` at the build output.
3. **Notices.** Add a `LICENSES/` or "Acknowledgements" screen with the FFmpeg LGPL text and source offer.
4. **Signing and notarisation** come later (out of scope now). Bundled dylibs must be signed with the app.

**Windows (Phase 3):**
- The same configure approach with `--enable-d3d11va --enable-hwaccel=h264_d3d11va`.
- Build with MSVC or MSYS2 and ship DLLs next to the executable.
- `build.rs` needs a Windows branch (or the `cc` crate at that point).

## Permissions the app needs (macOS)

- **App Sandbox** stays on. Incoming UDP needs `com.apple.security.network.server`, which is in both `DebugProfile.entitlements` and `Release.entitlements`. That is a standard entitlement, not a bypass.
- **macOS Application Firewall.** If it is enabled, macOS may ask to "allow incoming network connections" the first time. The app never changes firewall or network settings itself.
