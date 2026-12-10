# Nobair: project instructions

## Mission

Build a lightweight, offline, cross-platform FPV **spectator** application, so a group can watch live FPV video together on a computer instead of crowding around a phone. Later, other community members should be able to use it on their own machines, including Windows. The app is a spectator display, **never the pilot's primary flight display**. Name: **Nobair** (user decision, 2026-12-08). Internal identifiers keep their names: crate `fpv_core`, Dart package `fpv_spectator`, `fpv_*` C symbols, `apps/spectator/`.

Priorities, in order:

1. Minimal added latency.
2. Reliable, smooth live playback.
3. Simple outdoor setup.
4. Low resource use.
5. Fully offline.
6. Cross-platform portability.
7. Extensible to other receiver types.
8. A clean, consistent UX.

Up to two feeds at once (user decision, 2026-12-08): at most **1 DJI** (Cosmostreamer) **and 1 analog** (USB SDR adapter), shown side by side (default), single or picture-in-picture. No other multiview.

The analog receiver should reach feature parity with Kepyur's analog side (https://github.com/gilankpam/kepyur, GPL-2.0): scan, tune manually, fading stripes, last frame kept dimmed on loss, colour filter, diversity. **No HDZero** (user decision, 2026-12-10: no hardware to test it): Kepyur is built analog-only (`KP_HDZ=0`), and the app has no HDZero UI. Don't add it back without the user. The project licence (below) allows reusing Kepyur/wifi-sdr code: keep their copyright notices and attribution, and record what was reused and from which commit.

UX design: Figma file "FPV Spectator – UX" (https://www.figma.com/design/lWTWpPnKKJVVQyHgtKI3fx), summary in `docs/design/ux-notes.md`.

## Hardware

- MacBook Air M2 (16 GB), macOS 27.2.1, Xcode 27.2.
- DJI Goggles 2 (fw 01.13.00.00) paired with a DJI O4 Air Unit Pro (fw 01.00.07.00).
- Raspberry Pi 4B running Cosmostreamer.
- TP-Link Archer T4U **v3** (`2357:0115`, RTL8812BU, of Realtek's RTL8822B family), confirmed 2026-12-10. Analog test transmitter: iFlight Force LR FX 1 W (standalone on a LiPo, power level not settable; keep it a few metres away, short runs).

**Validated 2026-12-08:** O4 → Goggles 2 → USB → Pi/Cosmostreamer → direct Ethernet → Mac, as raw UDP H.264.

- Pi `192.168.77.1/24`, Mac `192.168.77.2/24`, no gateway or DNS.
- Cosmostreamer clients `192.168.77.2:3000`, block size 1400, RTSP off.
- Observed 1920×1080 H.264 at a reported 60 fps.
- Reference playback: `ffplay -f h264 -fflags nobuffer -flags low_delay -framedrop -probesize 32 -analyzeduration 0 udp://0.0.0.0:3000`.
- Measured 2026-12-08 (`docs/architecture/hardware-validation.md`): 133 ms from Mac screen through the drone camera to the macOS compositor; 0–34 ms behind the Pi's HDMI output.

**Do not modify that network or the Cosmostreamer configuration.** Don't hardcode its addresses, the `en8` interface or the video properties in the app.

## Current status (macOS MVP)

- **DJI via Cosmostreamer:** hardware validated 2026-12-08 (`docs/architecture/hardware-validation.md`).
- **Two-source app + analog receiver (Kepyur):** implemented 2026-12-08. **Analog: first hardware test passed 2026-12-10** (T4U v3, one PAL transmitter, about 3.5 min locked, `docs/architecture/hardware-validation.md`). **DJI + analog together: not tested on hardware.** HDZero removed 2026-12-10. Don't claim more than that evidence.
- The bridge switches the adapter to USB 3 before opening (it enumerates at USB 2, which is capped at 5 MS/s).
- Feature status for the public is the table in `README.md`. Keep it in sync with the evidence.
- Do not begin Windows, Linux, mobile or other receivers without the user.

**Phase 1 (direct Goggles 2 USB) is CLOSED at L2.** Registration and heartbeats worked, version → `e3`, and no video. Do **not** reopen it or repeat its experiments. Its tooling and detailed docs were removed on 2026-12-08 (user decision). `docs/research/phase1-conclusion.md` keeps the result; the rest is in git history (commit `402bad7`).

**Out of scope now:**

- direct DJI USB, firmware mods, USB gadget bridge;
- new receiver types beyond DJI/Cosmostreamer and Kepyur analog (HDZero included); Goggles 3;
- Windows/Linux/mobile implementations;
- more than the two feeds above, RTSP, recording, OBS, virtual camera, retransmission, audio, H.265 (unless the verified stream needs it);
- cloud, accounts, backend, database, telemetry;
- automatic network configuration;
- branding, distribution infrastructure, public releases, installers, auto-update, signing, notarisation.

## Architecture (agreed; details in docs/architecture/)

- **App:** Flutter + Dart (`apps/spectator`), Riverpod for state, SharedPreferences for settings, no router. A minimal dark UI where video is the focus.
- **Core:** Rust (`rust/`, crate `fpv_core`) owns both sources' lifecycles, UDP acquisition, sessions, diagnostics and one latest-frame presenter per source. It uses std threads (no Tokio needed so far) and has zero crate dependencies.
- **Analog** (ADR-0003): Kepyur's receiver, unmodified, from the pinned submodule `third_party/kepyur`, built analog-only (`KP_HDZ=0`, no HDZero decoder). It is built by `native/sdr/` (CMake: macOS compat shims plus the C bridge `fpv_sdr_*`) through the Cargo feature `sdr`. It outputs IOSurface BGRA buffers into presenter slot 1.
- **Media** (ADR-0001): FFmpeg libavcodec (H.264 parser + decoder) with the VideoToolbox hwaccel, behind one C shim (`rust/native/fpv_decoder.c`). Don't write a custom H.264 parser or decoder without measured need.
- **Bridge** (ADR-0002): a narrow C ABI (`rust/src/ffi.rs`, `rust/include/fpv_core.h`) used by Dart `@Native` bindings (control plane, 4 Hz status JSON) and the Swift `FlutterTexture` (hot path). flutter_rust_bridge was evaluated and not adopted for now.
- **Hot path:** decoded IOSurface-backed CVPixelBuffers go Rust → Swift texture → Flutter engine with no CPU copy. **Never** send decoded frames through Dart, Riverpod or bridge calls. Don't update widgets at frame rate. Keep decoding off the UI and raster threads.
- **Low-latency rules:**
  - Present the newest picture and drop only stale _decoded_ pictures.
  - Never drop compressed data needed for reference state.
  - On interruption, reset and resume at a random-access point.
  - Bound every queue.
  - Never present a frozen frame as live.
  - A bound UDP socket is "waiting", not "connected".
- **Platform code** is isolated: macOS in `apps/spectator/macos/Runner`. Windows will need D3D11 decode plus a BGRA shared-texture conversion (Phase 3).
- **Receivers publish platform buffers into a presenter slot** (DJI: decoded NV12, slot 0; analog: BGRA from Kepyur, slot 1). Create no modules for other receivers until they are implemented.

## Repository layout

```
CLAUDE.md, README.md, ACKNOWLEDGMENTS.md, LICENSE
apps/spectator/          Flutter app (lib/, test/, macos/)
rust/                    fpv_core: src/{api,config,diagnostics,ffi,receivers,sdr,session,video}, native/, include/, tests/
native/sdr/              Kepyur build wrapper for macOS + C bridge (fpv_sdr)
third_party/kepyur/      pinned submodule (GPL-2.0): analog receiver (HDZero part not built), wifi-sdr, devourer
docs/architecture/       ADRs, packaging, hardware validation
docs/third-party-licenses.md   licence inventory + redistribution blockers
docs/upstream-contributions.md possible upstream patches (none sent)
docs/firmware-inventory.md     Realtek firmware compiled into the analog build
docs/research/           Phase 1 conclusion (historical)
docs/prompts/            kickoff prompts
scripts/                 build-rust-core.sh
```

Only create paths needed by the current work. One repo, no microservices, no DI frameworks, no speculative abstractions. Upstream receiver code comes in only as pinned, **unmodified** git submodules (ADR-0003). Nobair-specific glue lives outside them (`native/sdr/`). Don't move a pin without a concrete reason.

## Build and test

- Rust: `cd rust && cargo test && cargo clippy --all-targets -- -D warnings && cargo fmt --check`.
- Flutter: `cd apps/spectator && flutter analyze && flutter test`.
- App: `cd apps/spectator && flutter build macos` (the Xcode phase builds the Rust core and Kepyur). Produces `Nobair.app`.
- DJI-only build (no Kepyur, libusb or SDR tools): `NOBAIR_SDR = 0` in `apps/spectator/macos/Runner/Configs/RustCore.local.xcconfig`; core alone: `cargo test --no-default-features`. Keep both configurations building.
- **Kepyur build prerequisites:**
  - submodules: see ADR-0003;
  - Homebrew `cmake ninja pkgconf libusb mipsel-linux-gnu-binutils`.
- **FFmpeg:** Homebrew FFmpeg is **development-only** (GPL build, absolute install names). Shipping needs a bundled minimal LGPL build (`docs/architecture/packaging.md`). Don't rely on Homebrew paths at runtime in anything distributed.
- **Tests** must not need Cosmostreamer, goggles, a drone or internet unless they are marked as hardware tests. Use the synthetic fixtures in `rust/tests/fixtures/` and localhost UDP.

## Code and commit style

Adopted from Mornye's CONTRIBUTING.md ("Code and Commit Style", read 2026-12-08):

- Follow `analysis_options.yaml`, `rustfmt`/`clippy` and existing module patterns.
- Prefer small functions and explicit error handling at platform boundaries (C ABI, FFI, Swift/Dart channels).
- Commit messages use [Conventional Commits](https://www.conventionalcommits.org/): `type(scope): short imperative summary`, lowercase, no trailing period.
  - Types: `feat`, `fix`, `docs`, `refactor`, `test`, `build`, `chore`, `perf`.
  - Scopes follow the area: `core` (rust/), `app` (apps/spectator), `macos`, `docs`, `build`.
  - Examples: `feat(core): add udp receiver session`, `fix(macos): keep dart ffi symbols in release`, `docs(architecture): add media pipeline adr`.
- One logical change per commit where practical.

## Safety and permissions

- **Bench only:**
  - remove props before powering a drone;
  - make sure the air unit has cooling;
  - don't arm;
  - take breaks if hardware gets hot.

  The user owns and operates the equipment and does every physical step. Give one action at a time during interactive hardware tests.

- **Ask before:**
  - installing any dependency (crates, pub packages, brew, cargo install);
  - running active hardware tests;
  - making changes outside the repo.

  Safe repo edits, local builds, synthetic and localhost tests, and passive inspection may proceed.

- **Never:**
  - sudo, disabling SIP, reduced security, kernel extensions, unsigned drivers, private APIs or entitlement bypasses;
  - modifying system network or firewall settings, or the Pi/Cosmostreamer configuration;
  - firmware flashing or goggles settings changes.
- **Never run ffplay and the app on the same UDP port at once.** Compare them one after the other.
- **Git:** don't commit, push, publish or open PRs without approval. Don't post, comment, contact maintainers or interact with public issues.
- **Don't claim anything you haven't run or seen.** No success claims from detection, ACKs, mock or fixture video. Report failures and skips as they are.

## Licence (user decision, 2026-12-08)

- Our own code is **GPL-2.0-or-later** (`LICENSE`). Every new source file starts with `SPDX-License-Identifier: GPL-2.0-or-later`.
- Distributed builds are a combined work under **GPL-2.0**, because wifi-sdr is GPL-2.0-only. Whoever shares a build must also make the matching source available.
- **Shipped FFmpeg must be LGPL-2.1-or-later:** no `--enable-version3`, no `--enable-gpl` extras such as x264/x265, no nonfree. LGPL-3 is not compatible with GPL-2.0-only. Homebrew FFmpeg stays development-only.
- **iOS App Store distribution conflicts with the GPL.** Raise it before any iOS/iPadOS phase.
- Changing the licence needs the user.
- **No release yet.** Blockers (FFmpeg, libusb bundling, Realtek firmware review, notices) are in `docs/third-party-licenses.md`. Update that file and `ACKNOWLEDGMENTS.md` whenever a dependency, pin or linked library changes.

## Research and engineering discipline

- **Record for sources:** URL, commit or tag, path or section, date checked, license.
- **Keep these separate:** observed, upstream-reported, inference, hypothesis and failed tests.
- **Before copying code:** review its license and NOTICE and keep attribution. GPL and LGPL components carry distribution obligations. Only add dependencies whose licences are compatible with GPL-2.0 (Apache-2.0 and LGPL-3/GPL-3-only code are not). Never copy proprietary DJI firmware or app binaries.
- **Never commit:** credentials, device serials, private footage, raw captures (`captures/`), proprietary binaries or unrelated logs. Fixtures must be synthetic or explicitly redistributable.
- **Changes:** short and reviewable, with tests. Document important decisions and trade-offs as ADRs.
- **Native code:** bounded timeouts, explicit cleanup on stop, crash and disconnect.
- **Diagnostics:** never fabricate metrics. Label unavailable ones (packet loss on raw UDP, end-to-end latency) as such.
