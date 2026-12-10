# Nobair

Nobair is an open-source FPV spectator app for watching live drone video together on a computer, instead of crowding around a phone or a pair of goggles.

It brings existing FPV receiver technologies into one desktop app, with a focus on low-latency video, a simple setup at the field, and working fully offline. Nobair is built with Flutter, Rust and native media libraries, with extensive AI assistance (see [How Nobair is developed](#how-nobair-is-developed)).

> **Safety:** Nobair is for spectators only. Never use it as the pilot's flight display.

## What it does

- Shows up to two live feeds at once: one **DJI** feed and one **analog** feed, side by side, single, or picture-in-picture.
- **DJI:** receives the raw H.264 stream that [Cosmostreamer](https://cosmostreamer.com/) on a Raspberry Pi sends over the network from DJI goggles, and decodes it with FFmpeg and Apple VideoToolbox (hardware decoding).
- **Analog:** uses [Kepyur](https://github.com/gilankpam/kepyur) to receive 5.8 GHz analog video with a supported USB Wi-Fi adapter working as a software-defined radio. Includes Kepyur's channel scan and manual tuning. Kepyur also receives HDZero; Nobair leaves that part out, because it has not been tested here.
- Shows signal loss clearly. A kept last frame is dimmed and labelled, never shown as live. Playback resumes by itself when the signal returns.
- No accounts, no cloud, no telemetry.

## What Nobair builds on, and what it adds

Nobair did not invent the video links, the radio or the decoders it uses. Those come from other projects, credited in [ACKNOWLEDGMENTS.md](ACKNOWLEDGMENTS.md):

- **Kepyur** (by Gilang) provides the whole analog receiver: scanning, demodulation and decoding. It builds on **wifi-sdr** and **devourer**.
- **Cosmostreamer** gets the DJI video out of the goggles and onto the network. It runs on the user's Raspberry Pi; Nobair contains none of its code.
- **FFmpeg** parses and decodes H.264.

Nobair's own work is the integration:
- the desktop app and its UI;
- receiving and presenting both sources with low added latency;
- passing decoded frames to the screen as GPU buffers without copying them;
- the macOS build of Kepyur (from outside its source tree);
- diagnostics.

## Status

| Feature | Status |
|---|---|
| DJI through Cosmostreamer (raw UDP H.264) | **Hardware validated** on macOS: live playback, hardware decoding, recovery after interruptions, 15 min fullscreen run |
| Analog reception through Kepyur | **First hardware test passed** (2026-12-10): Archer T4U v3, one PAL transmitter, locked at 50 fps |
| HDZero | **Not included** (removed 2026-12-10: no hardware to test it) |
| DJI and analog at the same time | Implemented, **awaiting hardware validation** (each source tested alone) |
| macOS on Apple Silicon | Supported (development builds only, see Limitations) |
| macOS on Intel | Not supported yet |
| Windows | Planned |
| Linux | Planned, not started |

What was measured with the DJI setup (one bench session, 2026-12-08, 1080p60, MacBook Air M2):
- About 133 ms from a timer on the Mac screen, through the drone camera and the whole DJI and Cosmostreamer chain, to the Mac's compositor.
- 0 to 34 ms behind the Raspberry Pi's own HDMI output.
- About 23% of one CPU core in fullscreen.

These are single-session numbers, not guarantees. Details and methods: [docs/architecture/hardware-validation.md](docs/architecture/hardware-validation.md).

## Known limitations

- **Development builds only.** The app links Homebrew's FFmpeg, which is a GPL-3.0 build, and Homebrew libusb, both by absolute path. These builds only run on a Mac with the same Homebrew packages and **must not be redistributed**. A redistributable build needs a minimal LGPL FFmpeg and libusb bundled inside the app, and a licence review of the Realtek firmware that the analog receiver includes. None of that is done yet ([docs/third-party-licenses.md](docs/third-party-licenses.md)).
- Apple Silicon only (arm64).
- The analog receiver has had one short hardware test (Archer T4U v3, one transmitter). No HDZero. Only the TP-Link Archer T4U v3 (RTL8812BU) has been tried.
- Analog video shimmers up and down by one line (each interlaced field is shown line-doubled, as in Kepyur). Most visible at the top edge.
- DJI support depends on Cosmostreamer. Direct USB from DJI goggles did not work ([docs/research/phase1-conclusion.md](docs/research/phase1-conclusion.md)).
- DJI colours are converted with the BT.601 matrix, but the stream is BT.709 (a Flutter limitation), so saturated colours shift slightly. A fix is prototyped but not yet tested on hardware.

## Build and run (macOS, development)

**You need:**
- Flutter 3.41+, Rust (rustup), Xcode and CocoaPods.
- Homebrew `ffmpeg` (development only).
- For the analog receiver, also:
  - Homebrew `libusb cmake ninja pkgconf mipsel-linux-gnu-binutils`;
  - the Kepyur submodules:

```sh
git submodule update --init third_party/kepyur
git -C third_party/kepyur submodule update --init third_party/wifi-sdr
git -C third_party/kepyur/third_party/wifi-sdr submodule update --init external/devourer
```

**Build:**

```sh
cd apps/spectator
flutter pub get
flutter build macos          # the Xcode build compiles the Rust core (and Kepyur) first
open build/macos/Build/Products/Release/Nobair.app
```

**DJI-only build.** You can skip the Kepyur submodules, libusb and the extra tools. Put `NOBAIR_SDR = 0` in `apps/spectator/macos/Runner/Configs/RustCore.local.xcconfig`, then build as above. The analog source then reports that it isn't included in this build.

**Use:**
- Both feeds always have a card. Switch the DJI card **On** (it listens on UDP port 3000 by default; change it in Settings → DJI) or the analog card **On**. Single, Side by side and PiP work at any time.
- Shortcuts:
  - **Space**: turn the main feed (the one in fullscreen, when there is one) on or off
  - **Tab** / **Shift+Tab**: next / previous layout (Single, Side by side, PiP)
  - **1 / 2 / 3**: layout
  - **X**: swap the two feeds
  - **C**: channels
  - **D**: diagnostics
  - **F**: the main feed alone, full screen and edge to edge (F or Esc returns). Double-click a tile to do the same for that feed. The window's green button still makes the whole app full screen.
  - **Esc**: close a panel, then leave the single-feed view or fullscreen
  - **⌘,**: settings
- Only one program can listen on a UDP port. Close ffplay or anything else using port 3000 first.

**Test without hardware:**

```sh
cd rust && cargo test                       # core, with synthetic H.264 fixtures
cd apps/spectator && flutter test           # UI and state, with fake receivers
```

A synthetic stream to watch:

```sh
ffmpeg -re -f lavfi -i testsrc2=size=1920x1080:rate=60 -c:v libx264 -preset ultrafast \
  -tune zerolatency -bf 0 -g 120 -b:v 20M -pix_fmt yuv420p -f h264 'udp://127.0.0.1:3000?pkt_size=1400'
```

## Documentation

- [docs/architecture/](docs/architecture/README.md): how it works, design decisions (ADRs), hardware validation.
- [docs/third-party-licenses.md](docs/third-party-licenses.md): licence inventory and what a release still needs.
- [docs/firmware-inventory.md](docs/firmware-inventory.md): the Realtek firmware inside the analog receiver.
- [docs/architecture/packaging.md](docs/architecture/packaging.md): build dependencies and the plan for a redistributable FFmpeg.
- [docs/upstream-contributions.md](docs/upstream-contributions.md): small macOS changes that could help upstream projects.
- [CLAUDE.md](CLAUDE.md): working rules for the AI assistant (and a compact project summary).

## Acknowledgements

Nobair stands on the work of other people:
- **[Kepyur](https://github.com/gilankpam/kepyur)** by Gilang and contributors, for the analog receiver.
- **[wifi-sdr](https://github.com/snokvist/wifi-sdr)** by snokvist and contributors, for turning Wi-Fi adapters into software-defined radios.
- **[devourer](https://github.com/OpenIPC/devourer)** by the OpenIPC contributors (built from snokvist's fork), for the userspace Realtek Wi-Fi driver.
- **[Cosmostreamer](https://cosmostreamer.com/)**, for streaming DJI goggles video over the network.
- **[FFmpeg](https://ffmpeg.org/)**, for H.264 parsing and decoding.
- **[libusb](https://libusb.info/)**, Flutter, Riverpod, and others.
- **[Mornye](https://github.com/mornyeapp/Mornye)** inspired the Flutter + Rust architecture and our commit conventions. No Mornye code is used.

Full list, roles and licences: [ACKNOWLEDGMENTS.md](ACKNOWLEDGMENTS.md).

## How Nobair is developed

Nobair is developed with extensive AI assistance using [Claude Code](https://claude.com/claude-code). Most of the code and documentation was written by the AI under the project owner's direction.

A person remains responsible for:
- the project's direction and architecture decisions;
- all hardware testing, which is done by hand on real equipment;
- reviewing what goes into the repository;
- any release.

Test results in this repository say whether they were measured, observed by eye, or only run with synthetic data.

## Licence

Nobair's own code is licensed under **GPL-2.0-or-later** ([LICENSE](LICENSE)).

Builds that include the analog receiver combine it with GPL-2.0-only code (wifi-sdr, and Realtek code in devourer). Such builds as a whole can only be distributed under GPL-2.0. If you share a build, you must also share the matching source code.

Third-party components keep their own licences: [docs/third-party-licenses.md](docs/third-party-licenses.md).
