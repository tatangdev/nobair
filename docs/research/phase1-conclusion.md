# Phase 1 conclusion: direct G2 live video on macOS

Date: 2026-12-07. Hardware: DJI Goggles 2 (identity `E3T ZV900 AC Jun  5 2026|10:33:04`, fw 01.13.00.00), DJI O4 Air Unit Pro (fw 01.00.07.00), MacBook Air M2, macOS 27.2.1, SIP on. Mac connected as USB host via Anker A8371 hub + Vention CTFB USB-A→C cable. The Phase 1 tooling (`research/dji/`), run log, source index and detailed reports were removed on 2026-12-08 once Phase 1 was closed. They remain in git history: `git show 402bad7:docs/research/experiment-log.md`, etc. The raw captures were deleted.

## Result
> Phase 1B corrections are already applied below.

**Inconclusive at evidence level L2** *(corrected from "documented negative")*. With stock firmware, stock macOS and no extra hardware, we could not get live aircraft video out of the Goggles 2 into the Mac. No video-like byte was seen on any interface in any run. *(corrected)* Several documented variants were not tested: an app version matching fw 01.13, a video subscription (`00/99 camcap_common`), and the RNDIS/UDP 9003 path. It is not a proof that no mechanism exists.

## What works (observed on our hardware)
| Step | Result |
|---|---|
| USB-A→C via hub | `2ca3:0020`, 8 interfaces, MI04 matches the upstream reference (L1) |
| USB-C↔C | Goggles become USB host and power source; Mac port becomes a USB device; nothing usable from the Mac |
| H1 heartbeat + identity on MI04 | Answered; model confirmed as Goggles 2 (L2) |
| Mobile identity exchange (`00/81` → reply → `00/82` → reply) | Works on PC MI04 (stage A) |
| `00/88` app registration from `10/1` | **Accepted** (`18 00 00 00`) |
| Goggles-initiated `00/88 19 00` app heartbeat | Starts ~1.5 s after registration; kept alive 15 s by answering |

## What did not happen
- Version step (`00/88 1d…`): rejected with `e3` for both documented payloads (G2 DJI Fly capture, third-eye G3 form).
- Registration from the mobile-app address `2/0`: no reply; the goggles only address `10/1` on USB.
- Any data on MI03/MI05/MI06/MI07 IN while registered: 0 bytes in 2 runs of ~17 s.
- Any H.264 / LogicLink video on MI04: control frames only (≤77 B, ~200 B/s), live view on.

## Why (best explanation, inference)
On the phone path, video is not a DUML message. It is a separate LogicLink stream (port 22346) on the Android-accessory link, where the goggles are USB host. PC mode has no such channel. We reproduced the control session and the goggles keep it alive, but they have nowhere to send the stream. The receiving side of the phone path needs a USB *device* (gadget). Apple documents no public API that lets a Mac act as one: IOUSBHost, USBDriverKit and AccessoryAccess are host-side, and the only Mac device-mode demo needs private entitlements, SIP off and a kext.

## Not tried, on purpose
- Replaying the DJI Fly start-up burst (~156 requests): bulk replay, out of bounds.
- Simulator mode, settings, firmware or file commands: out of bounds.
- Mac device mode via private APIs, SIP/AMFI changes or kexts: out of bounds.
- RNDIS (MI00/01): G2 evidence says no video there (o3); G3's Share Live View has no documented G2 equivalent.

## Open questions (if anyone revisits)
- Meaning of `e3` on the version step.
- Whether a future goggles firmware adds a PC-mode video path (watch goggles-bridge issue #60 passively).

## Options that need a scope decision (not started)
1. **Cosmostreamer → network → Mac** (hardware already owned): the fastest route to group viewing. The future app design already lists it as an optional source. Not a direct USB path.
2. **USB-gadget bridge** (e.g. Pi Zero 2 W in AOA mode forwarding H.264 to the Mac): proven upstream for G2 + O3 only. O4 Pro would need its own validation.
3. Stop Phase 1 here.

**Decision:** option 1 was taken (Phase 2, Cosmostreamer over Ethernet, validated 2026-12-08). Phase 1 is closed and its tooling removed.
