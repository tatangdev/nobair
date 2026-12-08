# ADR-0002: Flutter ↔ Rust boundary, a narrow C ABI over dart:ffi

- Status: **Accepted** (2026-12-08, chosen by the user from the options below).

## Context

The original plan named `flutter_rust_bridge` (FRB) as the preferred bridge, subject to a compatibility check. What the check found (read 2026-12-08):

- **FRB is compatible.** FRB 2.13.0 (2026-08-23, MIT) supports Dart 3.11 / Flutter 3.41.
- **Its default macOS build is the older path.** It uses cargokit, which is CocoaPods-based. The maintainer points Flutter 3.44+ SwiftPM users to a newer native-assets backend.
- **The reference project doesn't use FRB here.** Mornye's desktop app uses a hand-written C ABI `cdylib` with JSON dispatch over `dart:ffi`, not FRB. FRB appears only as a transitive need of one plugin.
- **Our control surface is tiny.** It's start, stop and status. The video hot path needs a C ABI anyway, because the Swift `FlutterTexture` must take buffers from Rust.

## Decision

One C ABI (`rust/src/ffi.rs`, declared in `rust/include/fpv_core.h`) serves two consumers:

| Consumer | Functions | Notes |
|---|---|---|
| Dart (`@Native` bindings, `lib/src/receiver/receiver_backend.dart`) | `fpv_receiver_start`, `fpv_receiver_stop`, `fpv_receiver_status_json`, `fpv_string_free` | Status is a flat JSON object, polled at 4 Hz. Strings go into Dart-owned buffers through leaf calls, so no allocator package is needed. |
| Swift texture (`macos/Runner/VideoTexturePlugin.swift`) | `fpv_texture_set_frame_callback`, `fpv_texture_take_latest` | Ownership of a +1 retained `CVPixelBuffer` passes to Flutter. |

How the pieces are built and connected:
- The Rust crate is a `staticlib`, force-loaded into the Runner by `RustCore.xcconfig`.
- The Xcode build phase "Build Rust core" runs `scripts/build-rust-core.sh` before Swift compiles.
- Dart resolves the symbols from the process.
- Every exported function catches panics. Errors come back as readable strings.

## Consequences

**Benefits:**
- No codegen step and no FRB runtime crate or Dart package.
- No CocoaPods/cargokit coupling, and nothing more to approve.

**Costs:**
- The JSON keys and the C header are hand-maintained. Both are covered by tests: Rust `ffi::tests`, Dart `models_test.dart`.

**Revisit FRB** (native-assets backend) if the API grows well beyond a handful of calls, or needs streams or async callbacks into Dart.

**Windows:** the same ABI. The crate gains a `cdylib` or static-link variant for the Windows runner (Phase 3).
