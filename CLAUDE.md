# FPV Spectator — project instructions

## Mission
Build an offline, native Apple Silicon macOS spectator viewer for group FPV flying. The MacBook is a spectator screen, never the pilot's primary flight display. Working name: FPV Spectator (provisional).

Primary hardware: MacBook Air M2 (16 GB RAM), DJI Goggles 2 with stock firmware, existing Cosmostreamer Pi for optional reference/control tests, and an ordered TP-Link Archer T4U (target V3, actual revision unverified until delivery). Record exact macOS/Xcode versions, goggles firmware and paired air unit before testing. Do not infer the air unit is O3.

## Current assignment (Phase 1 only)
Investigate direct USB live-video output from Goggles 2 to macOS. Produce reproducible evidence, not promises. Read `docs/research/dji-goggles-2.md` before touching hardware. The milestone is a valid, live, locally captured H.264 stream that can be decoded independently on macOS, with the Mac directly connected to the goggles and normal macOS security intact. A negative result with documented blockers is acceptable. Do not claim success based on device detection, a DUML ACK, simulator video input, or fixture playback.

Do not implement analog, HDZero, Goggles 3, GUI, recording, OBS integration, network streaming or other future features in this phase. Existing Pi/network/phone routes are optional controls only, not proof of direct reception. Do not post, comment, open issues/PRs, contact maintainers, or publish the project. Read public sources passively.

## Agreed architecture
- Native Swift + SwiftUI, Apple Silicon first; AppKit when needed for windows/fullscreen. Establish the actual minimum supported macOS after inspecting the host and API requirements; no unnecessary version constraint now.
- Swift concurrency for session lifecycle; libusb 1.0 via a small C interoperability layer for host-mode USB, if proven feasible. Do not assume libusb supports device/gadget mode. Keep dependency installation explicit and user-approved.
- Python 3 + PyUSB for isolated, disposable protocol probes; use a local virtual environment. Port only successful behavior into Swift. ffprobe/ffplay or equivalent local tools for initial validation, not a required runtime dependency of the future app.
- VideoToolbox + CoreVideo for digital decode; start with a simple native sample-buffer display or equivalent. Use MetalKit only if profiling or layout requirements warrant it. Keep USB and decode off the UI thread; bound frame queues and drop stale display frames. Do not arbitrarily discard compressed interframes needed for decoder state; recover at valid random-access frames when necessary.
- Analog later: native C/C++ Kepyur DSP, wifi-sdr/Devourer as verified by upstream; Swift interoperability through a narrow C ABI. Raw IQ stays native; emit timestamped frames, not IQ through UI bindings. Validate the T4U in upstream Kepyur first. No analog scaffolding yet.
- Future optional sources: AVFoundation UVC, Goggles 3, HDZero, Cosmostreamer network stream. No accounts, backend server, DB, Electron, Node runtime, Docker or cloud dependency for the app.
- SwiftPM for modules and CLI, Xcode for the app, CMake for native DSP only when needed. OSLog for app diagnostics. Swift Testing and pytest for automated tests.

## Repository layout (incremental, not a scaffolding checklist)
```
CLAUDE.md
README.md
docs/research/dji-goggles-2.md
docs/research/source-index.md
docs/research/experiment-log.md
research/dji/           # isolated Python probes, fixtures and tests
scripts/                # reproducible local commands if useful
packages/               # later: Swift video core and DJI receiver
apps/macos/             # later: SwiftUI app
native/sdr/             # later: C/C++ analog integration
```
Only create paths needed by the current phase. Keep downloaded upstream repositories and raw hardware captures local and gitignored; commit small, synthetic or explicitly redistributable fixtures only. Never commit device serials, credentials, unrelated logs, proprietary binaries or private footage. Use one repository, no needless abstraction or submodules before a concrete need.

## Safety and permissions
- Bench only: remove propellers before powering a drone, ensure air-unit cooling, do not arm, take breaks if hardware gets hot. User owns and operates the equipment.
- Read-only enumeration is the default. No firmware flashing, settings mutations, simulator-mode activation, random DUML commands, bulk writes, USB resets, driver detachment, custom descriptors, role switching or active registration until the specific operation is documented, reviewed and user-approved. No unbounded probing, arbitrary fuzzing or replay of entire captured sessions. Stop on unexpected behavior or disconnection.
- No disabling SIP, reduced security boot, kernel extensions, entitlement bypass, sudo, unsigned driver installation or changes to system USB configuration. Do not run third-party install scripts blindly. No hardware power/cable modifications. Do not rewire the Pi; if a Pi control is later used, follow its verified power isolation design and ask the user before any change.
- Ask before installing packages, running active hardware tests, or making changes outside the repo. Safe local file creation, source reads, synthetic tests and passive inspection may proceed. Do not claim to have run anything you have not run.

## Research discipline
Record source URL, exact commit SHA, path/line or section, date checked, license, model, firmware, air-unit pairing, direction of video and USB roles. Separate observed, upstream-reported, cross-model inference, hypothesis, and failed tests. Review license/NOTICE before copying code; retain attribution. Project license is undecided; no publishing or relicensing. GPL components may impose distribution obligations; process boundaries are not an automatic exemption. Do not copy proprietary DJI firmware or app binaries.

Use short, reviewable changes. Run appropriate tests and document exact commands/results. Keep stdout of a binary capture command clean (diagnostics stderr); log counts, errors, lengths and timing, not entire private video by default. Bounded timeouts, explicit device selection, predictable cleanup on Ctrl-C/disconnect. Make diagnostic commands usable without hardware via fixtures. Never pretend mock video is a real feed.

## Done for first handoff
1. Environment report and source index with pinned upstream versions.
2. Prioritized hypothesis matrix with stop criteria and prior negative evidence.
3. Read-only discovery probe and reproducible commands; parser tests from synthetic/allowed fixtures only if useful.
4. First bench checklist with explicit approval gates; no active tests performed without approval.
5. Honest status: what passed, what failed, what remains and exact next user action. No UI or unrelated work.
