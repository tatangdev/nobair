# Nobair

Offline, low-latency spectator viewer for group FPV flying: watch the live FPV feeds on a laptop instead of a phone screen.

- **Sources:** DJI (through a Raspberry Pi running Cosmostreamer) and analog / HDZero (through a USB Wi-Fi adapter, using Kepyur), side by side.
- **Stack:** Flutter UI, Rust core, FFmpeg/VideoToolbox.
- **Platforms:** macOS (Apple Silicon) first; Windows next.
- Never a primary flight display.

**Status 2026-12-08: Phase 2B macOS MVP implemented, ready for hardware validation.**

- **Verified (synthetic, localhost):** end-to-end playback inside the Flutter window of a synthetic 1080p60 raw UDP H.264 stream. VideoToolbox hardware decode about 2 ms per frame, about 60 fps decoded, signal-loss detection and auto-recovery.
- **Not yet done:** real Cosmostreamer validation and latency comparison (`docs/architecture/hardware-validation.md`).

Video source today: a Raspberry Pi running Cosmostreamer, sending **raw UDP H.264** to this computer (default port 3000).

## Quick start (development, macOS)

Needs:

- Flutter 3.41+, Rust (rustup), Xcode 27+ and CocoaPods;
- Homebrew `ffmpeg libusb cmake ninja pkgconf mipsel-linux-gnu-binutils` (development-only, see `docs/architecture/packaging.md`);
- the Kepyur submodules:

```sh
git submodule update --init third_party/kepyur
git -C third_party/kepyur submodule update --init third_party/wifi-sdr
git -C third_party/kepyur/third_party/wifi-sdr submodule update --init external/devourer
```

```sh
cd apps/spectator
flutter pub get
flutter build macos            # Xcode phase builds rust/ first
open build/macos/Build/Products/Release/Nobair.app
```

**Using the app:**

- Press **Start** (or Space) to listen on UDP 3000, or type another port first.
- Optional bind address and source filter are under the network-settings button.
- **F** toggles fullscreen, **D** shows diagnostics, **Esc** leaves fullscreen.
- Make sure no other program (for example ffplay) is using the port.

**Synthetic test stream** (no hardware):

```sh
ffmpeg -re -f lavfi -i testsrc2=size=1920x1080:rate=60 -c:v libx264 -preset ultrafast \
  -tune zerolatency -bf 0 -g 120 -b:v 20M -pix_fmt yuv420p -f h264 'udp://127.0.0.1:3000?pkt_size=1400'
```

**Tests:**

- `cd rust && cargo test`
- `cd apps/spectator && flutter test`

**Licence:** GPL-2.0-or-later (see `LICENSE`). Released builds are distributed under GPL-2.0, because the analog receiver builds on GPL-2.0-only components (Kepyur, wifi-sdr). If you share a build, share its source too.

**Docs:**

- `CLAUDE.md`: project rules, scope and architecture summary.
- `docs/architecture/`: architecture overview, ADR-0001 (media pipeline), ADR-0002 (Flutter↔Rust boundary), packaging and licensing, hardware validation plan.
- `docs/prompts/`: kickoff prompts.

---

# Phase 1 (closed): direct DJI Goggles 2 USB

Getting live video straight from the Goggles 2 over USB did not work with stock firmware and macOS (no video, evidence level L2). See `docs/research/phase1-conclusion.md`. The tooling and detailed research were removed on 2026-12-08 and remain in git history.
