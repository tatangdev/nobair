# FPV Spectator: direct USB research report (Phase 1, 1B and final session)

**Can stock DJI Goggles 2 send live aircraft video directly to a MacBook over USB?**

| | |
|---|---|
| Test date | 2026-12-07, 11:06–13:02 WIB (04:06–06:02 UTC) |
| Result | **Not achieved. Evidence level L2.** The Mac reaches an accepted app registration and a live heartbeat session with the goggles, but the version step is rejected (`e3`) and no video appeared on any USB interface in 12 active runs |
| Decision | **Direct Goggles 2 USB research is parked** (user decision, 2026-12-07). All tooling, tests, logs and local raw captures are preserved |
| Recommendation | Use the existing Cosmostreamer as a network video source for the Swift app. A USB-gadget bridge is the self-built alternative |
| Git | `9f2a558` (Phase 1/1B) on `main`; `e751d4e` (final session, park) on `research/dji-g2-final-usb`. Not pushed |
| Details | `experiment-log.md` (every run), `phase1b-analysis.md` (failure analysis), `logiclink-and-registration.md`, `source-index.md` |

This is a negative result for the *direct* path with the documented mechanisms we could test within the project's rules. It is not proof that no method exists.

---

## 1. Summary

**Goal:** a live H.264 stream captured directly on the Mac and decoded there, with stock goggles firmware, normal macOS security (SIP on) and no phone, Raspberry Pi or capture card.

**What works on our hardware:**
- The Mac enumerates the goggles (USB-A→C via hub) and reads their descriptors.
- Heartbeat and identity on the control interface MI04; model confirmed as Goggles 2 (`ZV900`).
- The phone-app identity exchange (`00/81` → reply → `00/82` → reply).
- **App registration accepted** (`18 00 00 00`). The goggles then send app heartbeats every second, which we answered for up to 15 s.

**What never happened:**
- An accepted version announcement. `"1.15."`, `"1.21.1"` and `"1.21.4"` (the DJI Fly version DJI pairs with our firmware) were all rejected with `e3`, except for one unexplained no-reply.
- A reply from the O4-era subscription target `8/1`.
- Any video-like data on MI04 or on the four other vendor interfaces, with live view on.

**Best-supported explanation (hypothesis, not proven):** on the phone path, video travels on a separate stream that needs the receiver to be a USB *device*. PC mode, with the Mac as host, offers the control session but apparently no video channel. Mac hardware can take the USB device role, but no public macOS API lets an app use it.

---

## 2. Test setup

### 2.1 Hardware and software

| Item | Value |
|---|---|
| Goggles | DJI Goggles 2, firmware **01.13.00.00**, identity `E3T ZV900 AC Jun  5 2026\|10:33:04` |
| Air unit | DJI **O4 Air Unit Pro**, firmware 01.00.07.00. Powered with a fan for live-view runs, props off, disarmed |
| Mac | MacBook Air M2, 16 GB, macOS 27.2.1 (26B131), **SIP enabled** |
| Toolchain | Xcode 27.2 / Swift 6.4.2, Homebrew libusb 1.0.30, ffmpeg 9.1 |
| Python | System Python 3.9.6 + project venv `research/dji/.venv` with **PyUSB 1.3.1 only** |
| USB-C↔C cable | Apple USB-C cable (iPhone 17 box) |
| USB-A↔C path | **Anker PowerExpand Direct 7-in-2 hub (A8371)**, which uses both left Mac ports, + **Vention CTFB USB-A 2.0 → USB-C, 480 Mbps** |

### 2.2 Rules followed

- No firmware changes, goggles settings changes, simulator/settings/file commands, SIP or system changes, `sudo`, kernel extensions, driver detachment or USB resets.
- Read-only discovery first. Every active run was approved by the user, bounded (time cap, write budget, single attempt) and preceded by a preflight:
  - no DJI Assistant or Chrome running;
  - exactly one matching device with the expected interface layout;
  - nothing else owning it.
- Each run stopped at the first unexpected reply. No fuzzing, command sweeps or bulk replay of captured traffic. `02/EB`/`02/E8` camera commands were never sent.
- Every sending command is a **dry run by default** and prints its exact bytes. `--execute` is needed to transmit.
- After every run, a post-check confirmed the goggles were still enumerated and no interface stayed claimed.

### 2.3 Interference found

On first enumeration, **DJI Assistant 2's background service (`DJIService`) had exclusive ownership of the goggles** and held MI03/MI04 open. It had been running since 2026-11-28. The user quit it before any active test, and the tools now refuse to transmit while it runs.

---

## 3. Background: three different USB setups

| Setup | USB host | Video direction | Stock Mac? |
|---|---|---|---|
| **PC mode** (goggles-bridge) | Mac | Mac → goggles (desktop *into* the lenses) | Works upstream. Gives the control channel only |
| **Android Open Accessory** (o3-usb-decoder, third-eye) | Goggles | Goggles → receiver (**live aircraft video**) | Receiver must be a USB *device*. Proven with a Raspberry Pi, not with a stock Mac |
| **iPhone (MFi) role swap** (dji_protocol, third-eye) | Goggles first, then the receiver | Goggles → receiver | Trigger needs the receiver to first pose as an iPhone (USB device). Same blocker |

All active tests used **PC mode**, the only setup where a stock Mac is a valid partner, and tried to run the phone-app session over it.

---

## 4. Tests and results

Times are local (WIB). Commands run from `research/dji/` with `.venv/bin/python -m fpv_probe …`.

### 4.1 Timeline

| # | Time | Test | Writes | Result |
|---|---|---|---|---|
| 1 | 11:06 | **Baseline**, goggles disconnected | 0 | Two built-in USB buses, no devices, 21 network interfaces |
| 2 | 11:16 | **USB-C↔C**, air unit off | 0 | Nothing enumerated. Goggles became **USB host and power source** (~500 mA into the Mac). Mac port data role **Device**, 480 Mbps link |
| 3 | 11:18 | **USB-A↔C via hub**, air unit off | 0 | `2ca3:0020` "DJI e3t", High Speed, 8 interfaces. MI04 matches the reference. microSD appeared as a USB disk. No network interface |
| 4 | 11:28 | **H1:** heartbeat + identity | 2 | Both answered (1.9 / 0.9 ms). **Model confirmed: Goggles 2.** Goggles also send `00/81` probes that ask for a reply |
| 5 | 11:33 | **Stage A:** answer one `00/81` | 2 | Goggles sent **`00/82` ~1 ms later**. The phone-app identity exchange works over PC mode |
| 6 | 11:45 | **Stage B:** identity + register + version (`"1.15."`), live view on | 5 | **Register accepted** (`18 00 00 00`). Version → `e3`; stopped by design |
| 7 | 11:47 | **B2:** same, keep listening after `e3` | 50 | Goggles started **app heartbeats** (`00/88 19 00`, ~1 Hz), kept alive 15 s. MI04 carried control traffic only |
| 8 | 11:52 | **B3a:** B2 + passive reads on MI03/05/06/07 | 50 | All four extra interfaces: **0 bytes** |
| 9 | 11:53 | **B3b:** B3a with third-eye's version `"1.21.1"` | 50 | Version → **`e3`**. No data on extra interfaces |
| 10 | 11:56 | **B4:** register/version from phone-app address `2/0` | 6 | **No reply.** Goggles only address `10/1` on USB |
| — | — | *Phase 1B: source-only analysis (§5), menu check (§4.5)* | — | — |
| 11 | 12:57 | **B5a:** version `"1.21.4"` (paired with fw 01.13) | 53 | Register accepted. **Version: no reply at all** (~16 s). 0 bytes elsewhere |
| — | — | B5b: timing change | — | **Not run.** Its condition ("B5a returns `e3`") was not met |
| 12 | 13:02 | **B5c:** B5a + `00/99 camcap_common` → `8/1` | 49 | Version → **`e3`** (B5a's silence not reproduced). **`8/1`: no reply**, stopped after 1 of 3 sends |

Every active run: device still enumerated afterwards, no interface left claimed, 0 checksum errors in received data. The user saw no change on the goggles screen during B5a/B5c.

### 4.2 USB descriptor (observed, test 3)

`2ca3:0020`, vendor "DJI", product "e3t", bcdUSB 2.10, bcdDevice 4.09, High Speed, 1 configuration.

| Interface | Class | Endpoints (512 B unless noted) | macOS binding |
|---|---|---|---|
| MI00 | `e0/01/03` RNDIS control | IN `0x82` interrupt 8 B | matched, but no network interface created |
| MI01 | `0a/00/00` CDC data | `0x81` / `0x01` | — |
| MI02 | `08/06/50` mass storage | `0x83` / `0x02` | `/dev/disk7`, 62.3 GB (not mounted, not touched) |
| MI03 | `ff/43/01` vendor | `0x03` / `0x84` | none; **silent** when read while registered |
| **MI04** | `ff/43/01` vendor | `0x04` / `0x85` | none; **control channel used in all tests** |
| MI05–07 | `ff/43/01` vendor | `0x05/0x86`, `0x06/0x87`, `0x07/0x88` | none; **silent** when read while registered |

This matches the layout upstream reports for Goggles 2 (and Goggles 3 / N3). The model was confirmed by the identity read, not by descriptors.

### 4.3 Control session on MI04 (observed)

DUML V1 frames; the Mac sends from `10/1` (the PC address DJI Assistant uses).

| Step | Mac → goggles | Goggles → Mac |
|---|---|---|
| Heartbeat | `00/00` → `28/0` | status `00`, bytes identical to the upstream G2 capture |
| Identity | `00/ff` → `28/1` | `E3T ZV900 AC Jun  5 2026\|10:33:04` |
| Identity probe | — | `00/81` from `28/5`, 64-byte `ZV900` record, ~1 Hz, wants reply |
| Probe reply | `00/81` response, `"APP"` record (third-eye layout) | `00/82` in ~1 ms |
| Follow-up reply | `00/82` response `00` | — |
| **Registration** | `00/88` → `28/1`, `17 0000 2300 "APP" … 02` | **`18 00 00 00` = accepted** |
| Version | `00/88` → `28/1`, `1d … "1.15."` / `"1.21.1"` / `"1.21.4"` | **`e3`** (one no-reply in B5a) |
| App heartbeat | reply `1a 00 00 00 00` | `00/88 19 00` from `28/1`, ~1 Hz after registration |
| Subscription (B5c) | `00/99 camcap_common` → `8/1` | **no reply**; no frame from any `8/x` module ever seen |
| Status push | — | `09/43` from `14/0`: `03` with air unit off, `00` with it on (possibly link state, unverified) |

Byte-exact regression fixtures of the transmitted and received frames are in `research/dji/tests/test_phase1b_fixtures.py` and `test_b5.py`.

### 4.4 Video search

Every run scanned all received bytes for H.264 start codes, LogicLink video headers (`55 CC 4A 57`) and bytes outside valid control frames.

| Run | MI04 bytes (all valid control frames) | Extra interfaces | Video markers |
|---|---|---|---|
| B2 | 3,222 | not read | 0 |
| B3a | 3,327 | 0 B each | 0 |
| B3b | 3,313 | 0 B each | 0 |
| B4 | 384 | 0 B each | 0 |
| B5a | 3,447 | 0 B each | 0 (one start-code match was zero padding inside a control frame) |
| B5c | 3,201 | 0 B each | 0 |

Success would have required decoded moving frames matching the goggles' view (L3). Byte patterns alone would not have counted.

### 4.5 Goggles menu check (user, visual only)

Settings › About, Transmission › Pilot and the shortcut menu on fw 01.13 show **no "OTG Wired Connection" or "Share Liveview" option**. No settings were changed.

---

## 5. Phase 1B: why the session fails (source-only analysis)

### 5.1 Error `0xE3`
- Our `e3` is a real result code. The reply is CRC-valid, seq-matched and ack-type 2, with a 1-byte payload. dji-firmware-tools defines ack type 2 as "ACK After Exec, return result code". Successful `00/88` replies instead echo an opcode (`18…`, `1d…`).
- DJI's published tables define **`0xE3` = INVALID_COMMAND_PARAMETER** (OSDK `DJI_CMD_RETURN_CODE`; PSDK `dji_error.h`). `0xE4` would mean "unsupported in current state". Applying these SDK tables to goggles firmware is an inference, consistent with other goggles codes (`e0` unsupported, `df` not found).

### 5.2 Version announcement audit
- The transmitted payloads are **byte-identical** to both references (G2 DJI Fly capture; third-eye G3): fields, length = chars + 1 with no NUL sent, routing, ack type, sequence, CRC.
- Only two things differed: the version value, and a 0.5 s delay after registration where the references send immediately.
- DJI's official release notes pair **fw 01.13 with DJI Fly 1.21.4** (also: 01.11 ↔ 1.15.8 with O4 support, 01.12 ↔ 1.16.0, 01.14 ↔ 1.21.16). B5a/B5c then showed `"1.21.4"` is rejected too, so the version value alone is not the cause.

### 5.3 Video subscriptions
- **N3 + O4 Air Unit Pro** (dji_protocol) starts video with `00/99 "camcap_common"` → `8/1` plus registration and no version message. Tested in B5c: `8/1` never answered.
- **G2 + O3** (o3-usb-decoder) needed camera commands `02/EB` + `02/E8` to the air unit's camera `1/0`. Their semantics and replies are undocumented, so they were **not sent**.

### 5.4 No documented way out of PC mode
No host-initiated command switches G2 into the phone transport. AOA and the iPhone role swap both need the receiver to be a USB device. The only PC-mode-compatible video path documented anywhere is Goggles 3's RNDIS/UDP 9003 service (Evols), which needs a "Share Liveview" setting that G2 does not show (§4.5).

### 5.5 macOS USB device mode: three layers
| Layer | Status |
|---|---|
| Hardware / port controller | **Capable**: in test 2 the port entered the Device role at 480 Mbps |
| Operating system | Internal device-mode support exists (2022 PoC on macOS 12) |
| Public developer API | **None documented**: IOUSBHost, USBDriverKit and AccessoryAccess (macOS 27) are host-side; ExternalAccessory keeps the Apple device as host |

Using device mode would need private entitlements or reduced system security, which this project rules out.

---

## 6. Hypotheses: final status

| Hypothesis | Status | Evidence |
|---|---|---|
| Version value too old (H-V) | **Weakened** | `"1.21.4"` also gets `e3` (B5c) |
| `00/99` subscription required (H-S) | **Negative as tested** | `8/1` never answers `10/1` over PC USB |
| Version must follow register immediately (H-T) | **Untested** | B5b condition not met; no source says it is required |
| RNDIS/UDP 9003 live-view service on G2 (H-R) | **Low** | No sharing setting on G2; module prepared, not run |
| PC mode has no video path (H-X) | **Best-supported, unproven** | Full control session reached; all five vendor interfaces silent for video |
| Mac as USB device (H-M) | **Blocked by policy/API** | Hardware capable; no public API |

### Evidence levels
| Level | Meaning | Status |
|---|---|---|
| L0 | Sources reviewed, environment recorded | ✅ |
| L1 | Exact descriptors observed, cable behaviour documented | ✅ |
| L2 | Bounded, approved control exchanges validated | ✅ registration + heartbeats; version not accepted |
| L3 | Live video decoded from direct Mac USB capture | ❌ |
| L4 | Sustained spectator preview | ❌ |

### Deliberately not done
- Replaying the DJI Fly start-up burst (~156 requests): bulk replay, out of bounds.
- Sending `02/EB`/`02/E8` or other commands with undocumented semantics.
- Simulator, settings, firmware or file commands; goggles settings changes.
- Private macOS device-mode APIs, SIP/AMFI changes, kernel extensions.

### Prepared but not run (kept for the future)
- **B5b:** version sent right after registration (timing only).
- **R1a/R1b:** userspace RNDIS link + documented UDP 9003 handshake. Dry run by default.
- **R1c:** combined MI04 registration + RNDIS session. Hypothesis only, not implemented.

### Revisit if
A new public source documents a PC-mode video path, the goggles firmware changes, or G2 gains a live-view sharing service.

---

## 7. Suggestions

The real goal is **watching FPV together on the MacBook**.

### Option 1: Cosmostreamer → network → Mac (recommended)
- **What:** the Cosmostreamer the user already owns streams the goggles' video to the Mac over Wi-Fi/Ethernet; the Swift app receives and displays it.
- **Pros:** hardware already owned; proven product; no USB role problems; already listed as an optional source in the app plan.
- **Cons:** not the direct USB path; one more device; possible network latency; its stream format must be documented.
- **First steps:** identify its output protocol, capture a short sample, decode it on the Mac with `ffprobe`/`ffplay`, and measure latency against the goggles screen.

### Option 2: USB-gadget bridge (e.g. Raspberry Pi Zero 2 W)
- **What:** a small Linux board acts as the "phone" for the goggles and forwards H.264 to the Mac over the network.
- **Pros:** open source; proven upstream with G2 + O3 (o3-usb-decoder); reuses our DUML, LogicLink and registration knowledge.
- **Cons:** only validated with an **O3**, so the O4 Pro needs its own test; extra hardware and power; network hop.

### Suggested path
Start with Option 1 to get a working spectator setup quickly. Keep Option 2 as a later, self-built alternative. Both are scope changes from "direct USB only".

---

## 8. Sources (pinned, read passively)

| Source | Revision | License | Used for |
|---|---|---|---|
| Ammaar-Alam/goggles-bridge | `f153064` | GPL-3.0 | G2 PC-mode control on macOS; captured G2 frames as test data |
| dr00min/o3-usb-decoder | `64c5801` | MIT | G2 + O3 video via AOA; G2 registration capture; camera subscriptions |
| wllm-rbnt/third-eye | `cce8d4b` | MIT | G3 AOA/iAP2; registration sequence; LogicLink |
| samuelsadok/dji_protocol | `50c71b6` | none (read only) | N3 role swap; N3 + O4 Pro start frames |
| Evols/dji-goggles-bridge | `72c5f1d` | CC-BY-4.0 | G3 RNDIS/UDP 9003 session (basis of R1, with attribution) |
| shinyquagsire23/macos_usb_gadget_poc | `c8349b4` | MIT (subdir) | Mac device mode needs private entitlement |
| o-gs/dji-firmware-tools | `962a13c` | GPL-3.0 | DUML ack types, command names |
| dji-sdk/Payload-SDK `dji_error.h` | `f3938d8` | NOASSERTION (read only) | Result codes |
| DJI OSDK ErrorCode reference | fetched 2026-12-07 | DJI docs | `DJI_CMD_RETURN_CODE` |
| DJI Goggles 2 Release Notes (2026-10-20 edition) | SHA-256 `5fae569c…94bcf` | DJI | Firmware ↔ DJI Fly pairing; O4 support |
| Apple developer documentation | fetched 2026-12-07 | Apple | IOUSBHost, USBDriverKit, AccessoryAccess, ExternalAccessory |

No code was copied from upstream. Captured packet bytes and documented constants are used as data with attribution. No community interaction took place; goggles-bridge issue #60 was only read (0 comments).

---

## 9. Deliverables

| Path | Content |
|---|---|
| `README.md` | Project status (parked) and bench guide |
| `docs/research/phase1-report.md` | This report |
| `docs/research/phase1b-analysis.md` | Session-failure analysis, final results, park decision |
| `docs/research/experiment-log.md` | Environment, hypotheses, every run with command and result |
| `docs/research/logiclink-and-registration.md` | Framing, registration sequence, stage A/B notes |
| `docs/research/source-index.md` | Pinned sources and cited passages |
| `docs/research/phase1-conclusion.md` | Short conclusion (superseded in detail by this report) |
| `docs/prompts/CLAUDE-KICKOFF-PROMPT.md` | Original kickoff prompt |
| `research/dji/fpv_probe/` | Discovery, DUML codec, LogicLink parser, H1/stage A/register (B–B5c) tools, passive readers, R1 RNDIS |
| `research/dji/tests/` | **169 offline tests** (pass; 1 optional trace scan skipped without its env var) |
| `scripts/capture_usb_state.sh` | Read-only USB/network snapshot |

### Reproduce
```sh
cd research/dji
PYTHONPATH=.:tests .venv/bin/python -m unittest discover -s tests          # offline tests
.venv/bin/python -m fpv_probe discover --libusb /opt/homebrew/lib/libusb-1.0.dylib   # read-only
.venv/bin/python -m fpv_probe register --version-variant dji-fly-1.21.4 --camcap \
    --continue-after-version-reject --passive-extra                        # dry run: exact bytes
.venv/bin/python -m fpv_probe rndis --stage b                               # dry run: R1b plan
```
Raw captures stay local in `captures/20261207-110611/` (gitignored).
