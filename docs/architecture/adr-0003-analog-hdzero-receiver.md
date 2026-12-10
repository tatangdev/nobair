# ADR-0003: Analog / HDZero receiver via Kepyur

> **Update 2026-12-10 (user decision): HDZero removed.** There is no HDZero hardware to test it with. Nobair builds Kepyur analog-only, with Kepyur's own switch `KP_HDZ=0` (`native/radio/radio.h`): `native/dsp/hdz` and `watch_hdz.cpp` are not compiled, and the bridge, the C ABI and the app have no HDZero scan, watch, format or UI. Kepyur stays unmodified. The HDZero notes below are history.

- Status: **Accepted, implemented; not yet validated on hardware** (2026-12-08). Built and tested assuming a TP-Link Archer T4U **v3** (RTL8812BU, USB `2357:0115`); the adapter arrives later.
- Licence: allowed by the project licence (GPL-2.0-or-later). Licence details per component: [third-party-licenses.md](../third-party-licenses.md).
- Supersedes the earlier project rule "one repo, no submodules" (Phase 2A `CLAUDE.md`). Upstream receiver code is now allowed only as pinned, unmodified submodules.

## Decision

Reuse Kepyur's native receiver, unmodified, as a pinned git submodule:
- `third_party/kepyur` at `bd401c4e0a0eed8d4669fdca9d3132200ed26568`;
- its `third_party/wifi-sdr` and `external/devourer` submodules only.

It is built for macOS by our own CMake wrapper (`native/sdr/`). The wrapper is driven from `rust/build.rs` through the Cargo feature `sdr`, which is on by default.

```text
RTL8812BU (USB, libusb) ─► wifi-sdr + devourer ─► kp::Radio (scan / watch, analog + HDZero DSP)
                                                     │ finished picture (R,G,B,0)
                                     native/sdr/fpv_sdr.cpp: → IOSurface BGRA CVPixelBuffer (one pass)
                                                     │ +1 retained buffer
                         rust/src/sdr: SdrSession → Presenter (slot 1) → Swift texture (source 1) → Flutter
```

**What Kepyur owns:** opening the adapter (about 5 s of chip bring-up), the scan across analog bands and HDZero R1–R8, the analog decoder (NTSC/PAL in colour, weak-signal hold), the HDZero decoder (960×720 with OSD), diversity (One/Combine/Best), the colour filter, HDZero formats, and status (pilots, lock, fps, bars, latency, USB faults).

**What we add:**
- **A macOS port without changing Kepyur:**
  - `compat/cores_macos.cpp` replaces the Linux CPU-affinity file. macOS has no thread pinning.
  - `compat/kp_macos_compat.h` provides `gettid()` returning -1. On macOS, `setpriority(PRIO_PROCESS, tid)` would take a *process* id, so the call must fail harmlessly rather than renice another process.
- **A C bridge (`fpv_sdr_*`)** that converts frames into GPU-shareable buffers. Pixels never reach Rust or Dart.
- **`SdrSession` in Rust:**
  - Opens the adapter on a helper thread; the status phase is `opening`.
  - Stop never blocks the UI: if the adapter is still opening, a reaper thread cleans up.
  - Reports state, fps and frame age, with Kepyur's full status nested under `radio`.
  - Releases the picture on retune and on stop.
- **The UI:** Channels panel, Tune manually, readout, Settings (see `docs/design/ux-notes.md`).

## Evidence (no adapter yet)

- **Kepyur's own self-tests**, built on this Mac (arm64, Apple clang): combine, decoder, weak_signal, pending_picture, hdz_format, hdz_picture and sim all passed. radio_unit was not built, because it needs the Linux affinity code.
- **The full receiver plus bridge links into the app.** Without an adapter, `open` fails within milliseconds with "adapter not found". The app shows "No supported USB Wi-Fi adapter found…", and the libusb bus scan runs inside the App Sandbox (entitlement `com.apple.security.device.usb`).
- **Rust tests:** no-adapter error, stop while opening returns in under 500 ms, out-of-band watch rejected.

## Not yet known (needs the adapter)

- Whether libusb inside the sandbox can claim the RTL8812BU on macOS, and whether chip bring-up succeeds.
- USB 3 throughput: HDZero needs 40 MS/s.
- CPU with DJI decode running at the same time.
- End-to-end latency, real scan results, and diversity on real antennas.
- Kepyur's Quest "jam" (stalls) did not occur on desktop Linux; macOS is untested.

## Build requirements (development)

- `git submodule update --init third_party/kepyur`
- `git -C third_party/kepyur submodule update --init third_party/wifi-sdr`
- `git -C third_party/kepyur/third_party/wifi-sdr submodule update --init external/devourer`
- Homebrew: `cmake`, `ninja`, `pkgconf`, `libusb`, and `mipsel-linux-gnu-binutils`. wifi-sdr assembles a small program that runs on the adapter's own processor.
- **Digital-only build** (added 2026-12-08): none of the above is needed if the analog receiver is left out.
  - Rust core only: `cargo build --release --no-default-features` (or `NOBAIR_SDR=0 scripts/build-rust-core.sh`).
  - App: put `NOBAIR_SDR = 0` in `apps/spectator/macos/Runner/Configs/RustCore.local.xcconfig` (gitignored), then `flutter build macos`. The app then links neither Kepyur nor libusb.
  - The C ABI stays the same: the `fpv_sdr_*` functions exist as stubs and return "This build does not include the analog / HDZero receiver.", which the app shows on the analog tile when someone presses Start.
  - Verified 2026-12-08: the digital-only app builds (22.5 MB instead of 25.1 MB), links no libusb or libc++, contains no Kepyur symbols and launches. `cargo test --no-default-features` passes.
