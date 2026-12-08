# FPV Spectator: Flutter app (macOS)

Build: `flutter pub get && flutter build macos`. The Xcode phase "Build Rust core" runs `../../scripts/build-rust-core.sh` first.

| Path | Purpose |
|---|---|
| `lib/src/receiver/` | Models + `@Native` bindings to the Rust core C ABI |
| `lib/src/state/` | Riverpod: settings (SharedPreferences), session (4 Hz status poll), video texture id |
| `lib/src/ui/` | Video view, control bar, diagnostics, settings dialog |
| `macos/Runner/VideoTexturePlugin.swift` | Flutter external texture fed from Rust, fullscreen |
| `macos/Runner/Configs/RustCore.xcconfig` | Links `rust/target/release/libfpv_core.a` and development FFmpeg |

**Development flags:**
- `--dart-define=FPV_AUTOSTART=true` starts the receiver at launch.
- `--dart-define=FPV_STATUS_LOG=true` prints status once per second.

Tests: `flutter test` (fake backend, no native library or hardware).
