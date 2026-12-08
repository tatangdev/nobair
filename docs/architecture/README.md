# Nobair architecture

Flutter UI + Rust core + FFmpeg/VideoToolbox, macOS first, Windows next.

```text
Flutter app (apps/spectator)               Riverpod state, SharedPreferences
  VideoView ── Texture(id) ◄────────────────────────────────┐ GPU buffer, no copy
  ControlBar / Diagnostics ── dart:ffi (4 Hz status) ──┐    │
                                                       ▼    │
Rust core (rust/)  api::receiver  ── Session ── net thread (UDP)
                                         └─ decode thread ─ FFmpeg parser + decoder
                                                             (VideoToolbox hwaccel)
                                         Presenter (latest frame) ──► Swift FlutterTexture
                                                                       (macos/Runner)
```

| Path                                                   | Contents                                                                |
| ------------------------------------------------------ | ----------------------------------------------------------------------- |
| `rust/src/config.rs`                                   | `UdpReceiverConfig` (port, bind address, source filter), timeouts       |
| `rust/src/receivers/udp.rs`                            | Bind with readable errors (port in use, foreign address), source filter |
| `rust/src/session/`                                    | Threads, bounded queue, counters, `Snapshot`                            |
| `rust/src/diagnostics/`                                | Receiver state derivation, rolling rates                                |
| `rust/src/video/`                                      | FFmpeg shim wrapper, owned platform buffer, latest-frame presenter      |
| `rust/native/fpv_decoder.c`                            | C shim over libavcodec (the only FFmpeg-facing code)                    |
| `rust/src/ffi.rs`, `rust/include/fpv_core.h`           | The C ABI used by Dart and Swift                                        |
| `apps/spectator/macos/Runner/VideoTexturePlugin.swift` | Texture registration and fullscreen                                     |
| `apps/spectator/lib/`                                  | UI, state, FFI bindings                                                 |

**Receiver states:**

- `idle`: no session.
- `waiting`: socket bound, no data. **Not** "connected".
- `receiving`: data arriving, no picture.
- `playing`: pictures arriving.
- `interrupted`: data stopped, so signal lost.
- `error`.

**Future receivers.** Other sources (analog SDR, HDZero, capture devices) will publish into the same `Presenter` as platform buffers. An analog receiver that already produces decoded frames skips the H.264 decoder entirely. Only one session is active at a time. No interface or modules exist for those receivers until they are implemented.

**Decisions:**

- [ADR-0001](adr-0001-media-pipeline.md): media pipeline (FFmpeg + VideoToolbox, Rust-owned UDP; media_kit and the custom parser rejected).
- [ADR-0002](adr-0002-flutter-rust-boundary.md): C ABI over dart:ffi instead of flutter_rust_bridge.
- [ADR-0003](adr-0003-analog-hdzero-receiver.md): analog / HDZero receiver via Kepyur (submodule, macOS build wrapper, C bridge).
- [packaging.md](packaging.md): dependencies, FFmpeg licensing, bundling plan.
- [hardware-validation.md](hardware-validation.md): Phase 2B real-hardware checks (pending).
