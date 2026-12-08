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
- DJI research: see `research/dji/README.md`.

**Licence:** GPL-2.0-or-later (see `LICENSE`). Released builds are distributed under GPL-2.0, because the analog receiver builds on GPL-2.0-only components (Kepyur, wifi-sdr). If you share a build, share its source too.

**Docs:**

- `CLAUDE.md`: project rules, scope and architecture summary.
- `docs/architecture/`: architecture overview, ADR-0001 (media pipeline), ADR-0002 (Flutter↔Rust boundary), packaging and licensing, hardware validation plan.
- `docs/prompts/`: kickoff prompts.

---

# Phase 1 (historical): direct DJI Goggles 2 USB research

> **PARKED 2026-12-07 at evidence level L2** (user decision after B5c).
>
> - Worked: registration accepted, app heartbeats kept alive over PC-mode MI04.
> - Failed: the version step was rejected (`e3`), and no video appeared on any interface.
>
> Tooling, tests, logs and local raw captures are preserved. Revisit only on a new public source for a PC-mode video path, a goggles firmware change, or a G2 live-view sharing service. The sections below are kept for reference; don't repeat these experiments.

Can stock DJI Goggles 2 send live aircraft video directly to a Mac over USB? Not achieved (control path reached L2 only). See:

- `docs/research/dji-goggles-2.md`: research brief
- `docs/research/source-index.md`: pinned upstream sources and what they actually show
- `docs/research/experiment-log.md`: hypotheses, prior negatives, run log
- `docs/research/phase1-report.md`: **Phase 1 report: results and recommendations**
- `docs/research/phase1b-analysis.md`: Phase 1B session-failure analysis
- `docs/prompts/CLAUDE-KICKOFF-PROMPT.md`: original project kickoff prompt
- `research/dji/`: `fpv_probe`, the read-only discovery and protocol probe tooling

## First passive hardware session (Phase 1, historical)

Everything below is read-only. You handle the physical side: bench only, **props off**, air-unit cooling, don't arm. Use only one cable setup at a time.

Before starting, write down: goggles firmware (goggles menu), air unit model and firmware, whether live view from the aircraft shows in the goggles, and each cable/adapter used (brand and type, USB-C↔C or USB-A↔C).

Before any hardware session, check that no other software is talking to the goggles. On 2026-12-07, DJI Assistant 2's background `DJIService` grabbed exclusive ownership of the goggles and opened MI03/MI04:

```sh
pgrep -fl 'DJIService|DJI Assistant' || echo "no DJI Assistant processes"
```

Quit DJI Assistant 2 from its menu if it is running. Don't kill its processes blindly; ask if it won't quit.

Prerequisite for step 3: the PyUSB venv in `research/dji/README.md`. **Ask Claude/approve before installing.** Steps 1–2 need nothing extra.

### 1. Baseline — goggles disconnected

```sh
cd "$(git rev-parse --show-toplevel)"
S="captures/$(date +%Y%m%d-%H%M%S)"; mkdir -p "$S"
{ sw_vers; uname -m; csrutil status; } > "$S/host.txt"
system_profiler SPUSBHostDataType -json > "$S/0-baseline-usb.json"
ioreg -p IOUSB -l -w 0                 > "$S/0-baseline-ioreg-usb.txt"
ioreg -l -w 0                          > "$S/0-baseline-ioreg-full.txt"
ifconfig -a                            > "$S/0-baseline-ifconfig.txt"
echo "$S"
```

Note: the brief's `SPUSBDataType` does not exist on this macOS (27.2.1). `SPUSBHostDataType` is the current name.

### 2. Connected — repeat once per cable setup

Power the goggles, wait for them to boot to the normal view with the aircraft link up, then connect. Use the same `S` as above (re-set it if you opened a new shell). Set `C` to the setup you are using:

- **A:** USB-C↔C data cable, Mac port directly → `C=a-usbc-usbc`
- **B:** USB-A↔C data cable through the Mac's USB-C-to-A adapter → `C=b-usba-adapter`

```sh
C=a-usbc-usbc      # or: C=b-usba-adapter
sleep 5
system_profiler SPUSBHostDataType -json > "$S/1-$C-usb.json"
ioreg -p IOUSB -l -w 0                 > "$S/1-$C-ioreg-usb.txt"
ioreg -l -w 0                          > "$S/1-$C-ioreg-full.txt"
ifconfig -a                            > "$S/1-$C-ifconfig.txt"
/usr/bin/log show --last 2m --style compact --predicate 'subsystem CONTAINS "usb" OR process == "kernel"' > "$S/1-$C-log.txt" 2>&1
diff "$S/0-baseline-ioreg-usb.txt" "$S/1-$C-ioreg-usb.txt" | grep -E 'idVendor|idProduct|USB Product Name|Device Speed|^[<>] *\+-o' | head -40
```

Expected from upstream, not yet observed here: with setup A, the goggles may take the host role and **nothing enumerates**. That is a result, not a failure, so record it and do not retry with other tricks. With setup B, upstream saw `2ca3:0020` at high speed with 8 interfaces.

Unplug, wait 10 s, and only then try the other setup.

### 3. Descriptor dump (after PyUSB install is approved)

While setup B (or whichever setup enumerated) is connected:

```sh
research/dji/.venv/bin/python -m fpv_probe discover --libusb /opt/homebrew/lib/libusb-1.0.dylib \
  > "$S/2-$C-fpv_probe.json"; echo "exit=$?"
```

This only reads cached descriptors. No claim, no configuration change, no writes.

### 4. Before sharing

The `captures/` directory is gitignored. Raw `ioreg`/`system_profiler` output contains serial numbers. Redact before pasting anywhere:

```sh
sed -E -e 's/("(USB Serial Number|kUSBSerialNumberString|Serial Number|serial_num)"[[:space:]]*[=:][[:space:]]*)"[^"]*"/\1"<redacted>"/g' FILE
```

Then share `$S/2-*-fpv_probe.json` and the `diff` lines with Claude. Stop and report if anything unexpected happens: disconnects, heat, the goggles leaving live view, or new popups.

### What needs separate approval later

Installing PyUSB; claiming any interface; sending the documented MI04 heartbeat/identity requests (H1); any listen on vendor endpoints (H2a); anything else. See `docs/research/experiment-log.md`.
