# DJI Goggles 2 direct macOS reception — research brief

Baseline: 2026-12-07. Research brief, not verified on Tatang's hardware. Goal: live aircraft video out of stock Goggles 2 directly into an Apple Silicon Mac; no phone, Pi, capture card, modified firmware or weakened macOS security in the final direct path.

## Evidence and references
The following are upstream claims/observations, not local results. Reopen sources, pin commits, record exact licenses and update this brief before implementation. Do not confuse DJI Goggles 2 with DJI FPV Goggles V2.

| Source | Why it matters | Boundary |
|---|---|---|
| [Goggles Bridge](https://github.com/Ammaar-Alam/goggles-bridge) / [PC protocol](https://github.com/Ammaar-Alam/goggles-bridge/blob/main/docs/PROTOCOL.md) | Native macOS host-mode transport and documented G2 control replies | PC-to-goggles video input, not aircraft video output |
| [Goggles Bridge issue #60](https://github.com/Ammaar-Alam/goggles-bridge/issues/60) | Passive watch for video-out research | A request/issue is not a working solution; check current status |
| [O3 USB decoder](https://github.com/dr00min/o3-usb-decoder) / [protocol notes](https://github.com/dr00min/o3-usb-decoder/blob/main/docs/protocol_notes.md) | Actual G2 + O3 output via Android Open Accessory on Pi | Pi is USB peripheral; O3 only validated by upstream; no macOS proof |
| [DJI mobile protocol](https://github.com/samuelsadok/dji_protocol/blob/master/usb_mobile_protocol.md) / [receiver script](https://github.com/samuelsadok/dji_protocol/blob/master/scripts/video_out_mobile.py) | Apple mobile negotiation, LogicLink and video output reference | N3 and Mavic examples, not G2 validation |
| [third-eye](https://github.com/wllm-rbnt/third-eye) | G3 AOA/iAP2 and role reversal on Linux | Not a G2 or macOS demonstration |
| [macOS USB gadget PoC](https://github.com/shinyquagsire23/macos_usb_gadget_poc) | Evidence of Apple Silicon/macOS device-mode capabilities | Old macOS 12 private API/entitlement workaround; research only, not approved for execution |
| [Evols DJI receiver](https://github.com/Evols/dji-goggles-bridge) | Separate desktop receiving implementation, compare model-specific transports | Other goggles; do not confuse with Ammaar-Alam's sender |
| [DJI firmware tools](https://github.com/o-gs/dji-firmware-tools) | DUML framing and command documentation | Do not execute firmware tools or infer undocumented commands are safe |

### Transport facts and caveats
- G2 PC mode documented by Goggles Bridge: VID:PID `2ca3:0020`; MI04 vendor bulk (`ff/43/01`), IN `0x85`, OUT `0x04`, max packet 512 bytes. Stock firmware 01.11/01.12/01.14 tested upstream. These are reference descriptors, not assumptions for local devices.
- Upstream reports macOS libusb can claim MI04; heartbeat and identity respond outside Virtual Flight. In Virtual Flight, USB-C to USB-C can cause the Mac to become a peripheral; USB-A to USB-C via a standard Mac adapter keeps host mode in the documented setup. No need to enter Virtual Flight for baseline discovery.
- G2 output demonstrated on Pi using AOA: goggles host, receiver peripheral. LogicLink-like framing begins `55 CC 4A 57` for video and H.264 elementary stream follows. Verify exact length field semantics per source/version; do not assume all 4 remaining bytes represent a 32-bit length across models. Handle fragmentation, coalescing, length bounds and corrupt data.
- Some DJI mobile implementations reverse USB roles and expose `2ca3:1002` after negotiation; verified on other devices. G2 support and unprivileged Mac initiation are unknown. A normal libusb host cannot create an arbitrary peripheral or guarantee role reversal. A VM does not automatically solve the physical USB controller problem.
- Earlier PC/RNDIS and passive bulk experiments did not establish live video. Recheck upstream logs, including whether MI03–MI07 received active commands; silence does not prove that an interface is incapable of video. No broad port scans or command sweeps.
- Existing G2/O3 receiver upstream reports approximately 50 fps and 5–8 Mbps. These are contextual observations, not guaranteed targets for our air unit, firmware or Mac.

## Hypotheses, in order
| ID | Hypothesis | Evidence sought | Gate / stop rule |
|---|---|---|---|
| H0 | Mac sees G2 in ordinary PC host mode | Before/after descriptors, exact VID/PID, interface and endpoint maps, cable-specific behavior | Passive only. If no enumeration, check data cable, adapter, power and accessory permission; report instead of forcing roles. |
| H1 | PC-mode control transport is usable | Documented identity/heartbeat replies matching expected device, route and sequence | Separate approval for exact command(s), timeout, rate and cleanup. No simulator or settings commands. Stop on unexpected replies. |
| H2 | PC-mode interfaces provide a live-view path | Source-supported registration plus repeatable video on a documented endpoint | Review previous failed experiments first. Propose a minimal exact command plan and request approval. No raw command replay across models. If no credible command mapping, mark blocked rather than guess. |
| H3 | G2 can expose an iAP2/mobile interface to a stock Mac | G2-specific protocol evidence and supported OS mechanism | Paper research first; no private APIs or role-switch experiments without review. If no supported path, mark unresolved or blocked. |
| H4 | A separate proven transport can validate the parser/decoder | Allowed upstream fixture or existing Pi output as optional control | Does not count as direct Mac success. Do not modify Pi or power wiring; not part of initial phase. |

## First bench session (after approval for hardware operations)
1. Record `sw_vers`, `uname -m`, Xcode/Swift/Python/libusb versions if installed; note exact goggles firmware and paired air-unit model, live view state and cables. Preserve SIP.
2. Baseline with goggles disconnected: `system_profiler SPUSBDataType`, `ioreg -p IOUSB -l -w 0`, `ifconfig -a`. Redact serials/identifiers before sharing or committing.
3. Repeat connected with a known-good USB-C to USB-C data cable, then USB-A to USB-C data cable through a USB adapter on the Mac. Only one setup at a time; no DIY cables. Compare results with baseline. User handles connection and safe bench prep.
4. Use a read-only PyUSB descriptor enumerator to report configurations/interfaces/endpoints and USB speeds. Do not set configuration, claim, reset or detach devices during discovery. Handle permission errors cleanly. Do not target unrelated USB devices.
5. Review results with user. If H0 is positive, propose a specific documented MI04 identity/heartbeat experiment with expected reply and bounded duration; do not execute without explicit approval. Only after this consider a separately approved live-view experiment.
6. If a stream appears, capture a short bounded sample from the approved transport, save to ignored local directory, preserve provenance, use `ffprobe -v error -f h264 -show_streams capture.h264` and `ffmpeg -v error -f h264 -i capture.h264 -f null -` (adapt for actual codec), then compare decoded moving frames with the live goggles scene. No flight required. Record duration, resolution, frame count, bytes, error count, time to first decoded frame and dropped/reconnect behavior if measured. Distinguish file playback and live capture. Ask before capturing footage.

## CLI contract (proposed; implement discovery first)
```
python -m fpv_probe discover       # descriptors only, no USB writes
python -m fpv_probe inspect        # optional detailed JSON for selected DJI device
python -m fpv_probe handshake      # NOT implemented/enabled until approved
python -m fpv_probe capture        # NOT implemented/enabled until protocol proven
```
These are intended interfaces, not commands that already exist. A future Swift CLI may replace the research Python tool. Discovery must run with no hardware and report a clear absence; ambiguous matches fail closed. Never run an active command by default. No dependency installs or device modifications on startup.

## Offline testing
- Synthetic descriptors and fake USB transport for enumeration and error handling.
- If parser useful now, synthetic framing tests for split/coalesced packets, invalid lengths, bounded buffering, non-video channels and EOF. Verify DUML CRCs against permitted reference vectors, not guessed constants. Avoid importing unreviewed third-party code.
- Optional permitted H.264 fixture for decoding independently; fixture playback is not a hardware test.
- Document how to run tests with no devices. Do not claim hardware tests from mocks.

## Success levels
- L0: source review and environment recorded.
- L1: exact G2 descriptors observed on Mac, cable behavior documented.
- L2: bounded approved control exchanges validated.
- L3: live video bytes identified, valid decoded moving frames from direct Mac USB capture.
- L4: sustained spectator preview (later, with latency/stability measurements).
Do not jump levels. After L3, port proven transport/session into Swift and start a minimal native viewer. Measure latency with a synchronized visual event rather than inferring end-to-end latency from decode timings.

## Future analog milestone (not current scope)
Ordered Archer T4U: verify V3, RTL8812BU-family, `2357:0115`, SuperSpeed link, then validate upstream [Kepyur](https://github.com/gilankpam/kepyur) in Chrome before native integration. Review [wifi-sdr](https://github.com/snokvist/wifi-sdr), [Devourer](https://github.com/OpenIPC/devourer) and Kepyur's actual pinned dependencies/license. Compare actual USB throughput and CPU/thermal load; no assumed reception range. Future native DSP integration must preserve low-copy frames and source isolation. No work on analog until hardware arrives and user changes scope.
