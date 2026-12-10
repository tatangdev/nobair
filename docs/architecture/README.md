# Nobair architecture

Flutter UI + Rust core. Two sources at most: DJI through Cosmostreamer (FFmpeg/VideoToolbox) and analog through Kepyur (built without HDZero). macOS (Apple Silicon) first; Windows is planned.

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

**Two sources, two presenters.** The DJI session publishes decoded NV12 buffers into presenter slot 0. The analog session (`rust/src/sdr`, Kepyur through `native/sdr`) publishes BGRA buffers into slot 1, skipping the H.264 decoder. Both can run at the same time, each with its own threads and Flutter texture. No modules exist for other receivers.

| Path | Contents |
|---|---|
| `rust/src/sdr/`, `rust/src/api/sdr.rs` | Analog session: open on a helper thread, status, stop/reaper |
| `native/sdr/` | CMake wrapper that builds Kepyur unmodified for macOS, compat shims, C bridge `fpv_sdr_*` |
| `third_party/kepyur/` | Pinned upstream submodule (see `ACKNOWLEDGMENTS.md`) |

**Decisions:**

- [ADR-0001](adr-0001-media-pipeline.md): media pipeline (FFmpeg + VideoToolbox, Rust-owned UDP; media_kit and the custom parser rejected).
- [ADR-0002](adr-0002-flutter-rust-boundary.md): C ABI over dart:ffi instead of flutter_rust_bridge.
- [ADR-0003](adr-0003-analog-hdzero-receiver.md): analog receiver via Kepyur (submodule, macOS build wrapper, C bridge; HDZero removed 2026-12-10).
- [packaging.md](packaging.md): dependencies, FFmpeg licensing, bundling plan.
- [hardware-validation.md](hardware-validation.md): real-hardware results. DJI/Cosmostreamer validated 2026-12-08; analog first run 2026-12-10.
- [../third-party-licenses.md](../third-party-licenses.md): licence inventory and redistribution blockers.
