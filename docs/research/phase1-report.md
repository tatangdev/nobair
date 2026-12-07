# FPV Spectator: Phase 1 report

> **Status 2026-12-07: direct Goggles 2 USB research is PARKED** (user decision after B5c). Evidence level L2: registration accepted and app heartbeats kept alive over PC-mode MI04; version step rejected (`e3`); no video on any interface. Tooling, tests, logs and local raw captures are preserved. Revisit only on a new public source for a PC-mode video path, a goggles firmware change, or a G2 live-view sharing service.
>
> **Phase 1B corrections (2026-12-07):** several conclusions below were too strong. See `phase1b-analysis.md` §12. In short: the result is **inconclusive**, not a documented negative. `e3` matches DJI's published code "invalid command parameter". The version value, a video subscription and an RNDIS/UDP path remain untested. Corrected sentences are marked *(corrected)*.

**Can stock DJI Goggles 2 send live aircraft video directly to a MacBook over USB?**

| | |
|---|---|
| Date of tests | 2026-12-07, 11:06–11:56 WIB (04:06–04:56 UTC) |
| Result | **Inconclusive at evidence level L2** (corrected by Phase 1B). The control path reached an accepted, kept-alive app registration, but the session was **not fully initialized** (version rejected with `e3`, no video subscription sent). No video was received |
| Recommendation | Use the existing Cosmostreamer as a network video source for group viewing, or build a small USB-gadget bridge. Both are scope changes |
| Detailed logs | `experiment-log.md`, `logiclink-and-registration.md`, `source-index.md`, `phase1-conclusion.md` |
| Raw data | `captures/20261207-110611/` (local only, gitignored) |

---

## 1. Summary

The goal of Phase 1 was a live H.264 stream from the goggles, captured directly on the Mac and decodable there. The constraints were stock firmware, normal macOS security (SIP on), and no phone, Raspberry Pi or capture card.

We tested every documented mechanism that fits those rules, step by step, with each hardware run bounded and logged:

- **What works:** the Mac sees the goggles over USB and can talk to their control interface. It completes the same identity exchange the DJI Fly phone app uses. **The goggles accept our app registration** and keep a heartbeat session running with the Mac.
- **What fails:** the next step, the version announcement, is rejected with error code `e3`. **No video data appeared on any USB interface in any run, even with live view on.**
- **Hypothesis, not established** *(corrected)*: on the phone path, video travels as a separate stream that needs the receiver to be a USB *device*, and PC mode may have no channel for it. This cannot be distinguished from an incomplete session, because the version step never succeeded and no video subscription was sent.

This is a negative result for the *direct* path. It is not proof that no method exists.

---

## 2. Test setup

### 2.1 Hardware and software

| Item | Value |
|---|---|
| Goggles | DJI Goggles 2, firmware **01.13.00.00**, identity `E3T ZV900 AC Jun  5 2026\|10:33:04` |
| Air unit | DJI **O4 Air Unit Pro**, firmware 01.00.07.00 (powered with a fan for live-view runs) |
| Mac | MacBook Air M2, 16 GB, macOS 27.2.1 (26B131), SIP enabled |
| Toolchain | Xcode 27.2 / Swift 6.4.2, Homebrew libusb 1.0.30, ffmpeg 9.1 |
| Python | System Python 3.9.6 + project venv `research/dji/.venv` with **PyUSB 1.3.1 only** |
| USB-C↔C cable | Apple USB-C cable (iPhone 17 box) |
| USB-A↔C path | **Anker PowerExpand Direct 7-in-2 hub (A8371)** + **Vention CTFB USB-A 2.0 → USB-C, 480 Mbps** |
| Mac port | Rear-left USB-C. The A8371 hub uses both left ports |

### 2.2 Safety rules followed

- No firmware changes, no settings, simulator or file commands, no SIP or system changes, no `sudo`, no kernel extensions, no driver detachment.
- Read-only discovery first. Every active run was approved, bounded in time and number of writes, and preceded by a preflight check: no DJI Assistant running, exactly one matching device, interface layout as expected.
- Each run stopped at the first unexpected reply. There was no fuzzing, no command sweeps and no bulk replay of captured traffic.
- Every sending command is a **dry run by default** and prints its exact bytes. Transmitting needs `--execute`.

### 2.3 Software interference found and removed

During the first enumeration, **DJI Assistant 2's background service (`DJIService`) had exclusive ownership of the goggles** and held the control interface open. It had been running since 2026-11-28. It was quit before any active test, and the tool now refuses to transmit while it runs.

---

## 3. Background: three different USB setups

Getting video out of the goggles is easy to confuse with three different things:

| Setup | Who is USB host | Video direction | Status for a stock Mac |
|---|---|---|---|
| **PC mode** (goggles-bridge) | Mac | Mac → goggles (desktop *into* the lenses) | Works upstream. Only proves the control channel |
| **Android Open Accessory** (o3-usb-decoder, third-eye) | Goggles | Goggles → receiver (**live aircraft video**) | Receiver must be a USB *device*. Proven with a Raspberry Pi, not possible on a stock Mac |
| **iPhone (MFi) role swap** (dji_protocol, third-eye) | Starts as goggles, then the receiver | Goggles → receiver | Trigger needs the receiver to first pretend to be an iPhone as a USB device. Same blocker |

Phase 1 tested whether the phone-app session can run over **PC mode**, the only setup where a stock Mac is a valid partner.

---

## 4. Tests and results

All times are local (WIB). Commands run from `research/dji/` with `.venv/bin/python -m fpv_probe …`.

### 4.1 Timeline

| # | Time | Test | Writes | Result |
|---|---|---|---|---|
| 1 | 11:06 | **Baseline**, goggles disconnected | 0 | Two built-in USB buses, no devices, 21 network interfaces |
| 2 | 11:16 | **USB-C↔C**, air unit off | 0 | Nothing enumerated. The goggles became **USB host** and powered the Mac (~500 mA). The Mac port reported data role **Device**, 480 Mbps link |
| 3 | 11:18 | **USB-A↔C via hub**, air unit off | 0 | `2ca3:0020` "DJI e3t", **High Speed**, 8 interfaces. Control interface MI04 matches the reference exactly. Goggles' microSD appeared as a USB disk. No network interface. DJIService owned the device (see 2.3) |
| 4 | 11:28 | **H1:** heartbeat + identity | 2 | Both answered (1.9 ms / 0.9 ms). **Model confirmed: Goggles 2 (ZV900).** Goggles also sent `00/81` "who are you" probes asking for a reply |
| 5 | 11:33 | **Stage A:** answer one `00/81` probe | 2 | Goggles sent the next step, **`00/82`, ~1 ms later**. The phone-app identity exchange works over PC mode |
| 6 | 11:45 | **Stage B:** identity + registration + version, live view on | 5 | **Registration accepted** (`18 00 00 00`). Version rejected (`e3`), so the run stopped by design |
| 7 | 11:47 | **B2:** same, keep listening after the version reject | 50 | Goggles started **app heartbeats** (`00/88 19 00`, ~1 Hz). The session stayed alive 15 s. **MI04 carried control traffic only** (3,222 B, max frame 77 B) |
| 8 | 11:52 | **B3a:** B2 + passive reads on MI03/05/06/07 | 50 | All four extra interfaces: **0 bytes** |
| 9 | 11:53 | **B3b:** B3a with third-eye's version payload | 50 | Version **`e3` again**. 0 bytes on extra interfaces. No video |
| 10 | 11:56 | **B4:** register/version from the phone-app address `2/0` | 6 | **No reply.** The goggles only address `10/1` on USB |

After every active run, a post-check confirmed that the goggles were still enumerated, no interface stayed claimed, and the received data had zero checksum errors.

### 4.2 USB descriptor (observed, test 3)

`2ca3:0020`, vendor "DJI", product "e3t", bcdUSB 2.10, bcdDevice 4.09, High Speed, 1 configuration.

| Interface | Class | Endpoints (all 512 B unless noted) | macOS binding |
|---|---|---|---|
| MI00 | `e0/01/03` RNDIS control | IN `0x82` interrupt 8 B | Matched, but no network interface created |
| MI01 | `0a/00/00` CDC data | `0x81` / `0x01` | — |
| MI02 | `08/06/50` mass storage | `0x83` / `0x02` | `/dev/disk7` "File-Stor Gadget", 62.3 GB (not mounted, not touched) |
| MI03 | `ff/43/01` vendor | OUT `0x03` / IN `0x84` | none (silent when read) |
| **MI04** | `ff/43/01` vendor | OUT `0x04` / IN `0x85` | none. **Control channel used in all tests** |
| MI05–07 | `ff/43/01` vendor | `0x05/0x86`, `0x06/0x87`, `0x07/0x88` | none (silent when read) |

This matches the layout upstream reports for Goggles 2, and also Goggles 3 / N3. Descriptors alone cannot identify the model; the identity read did.

### 4.3 Control session on MI04 (observed)

All frames use DUML V1. Addresses are written as `type/index`. The Mac sends from `10/1`, the PC address used by DJI Assistant.

| Step | Mac → goggles | Goggles → Mac |
|---|---|---|
| Heartbeat | `00/00` to `28/0` | status `00`, bytes identical to the upstream G2 capture |
| Identity | `00/ff` to `28/1` | `E3T ZV900 AC Jun  5 2026\|10:33:04` |
| Identity probe | — | `00/81` from `28/5`, 64-byte record `ZV900` + `05 1c…` twice, ~1 Hz, wants reply |
| Probe reply | `00/81` response: `00` + `"APP"` + `00 02…` + `05 1c…` (third-eye layout) | `00/82` follows in ~1 ms |
| Follow-up reply | `00/82` response `00` | — |
| **Registration** | `00/88` to `28/1`, `17 0000 2300 "APP" … 02` (G2 DJI Fly capture) | **`18 00 00 00` = accepted** |
| Version | `00/88` to `28/1`, `1d … "1.15."` or `1d … "1.21.1"` | **`e3`** (error, meaning unknown) |
| App heartbeat | reply `1a 00 00 00 00` | `00/88 19 00` from `28/1`, ~1 Hz after registration |
| Status push | — | `09/43` from `14/0`: payload `03` with the air unit off, `00` with it on (possibly link state, unverified) |

### 4.4 Video search

In every run the tool scanned all received bytes for H.264 start codes, LogicLink video headers (`55 CC 4A 57`) and any data that wasn't a valid control frame.

| Run | MI04 bytes | Extra interfaces | Video markers |
|---|---|---|---|
| B2 | 3,222 (all control frames) | not read | 0 |
| B3a | 3,327 | 0 B each | 0 |
| B3b | 3,313 | 0 B each | 0 |
| B4 | 384 | 0 B each | 0 |

Even an H.264-looking byte pattern wouldn't have counted as success. The criterion was decoded moving frames matching the goggles' view (L3).

---

## 5. Research findings

### 5.1 Upstream sources (pinned)

| Source | Commit | License | What it shows |
|---|---|---|---|
| Ammaar-Alam/goggles-bridge | `f153064` | GPL-3.0 | G2 PC-mode control on macOS; video *into* goggles only |
| dr00min/o3-usb-decoder | `64c5801` | MIT | G2 + **O3** live video out, Raspberry Pi as USB gadget |
| wllm-rbnt/third-eye | `cce8d4b` | MIT | **G3** video out on Linux; registration sequence; "a laptop cannot do this" |
| samuelsadok/dji_protocol | `50c71b6` | none (read only) | N3 iPhone role swap, LogicLink ports |
| shinyquagsire23/macos_usb_gadget_poc | `c8349b4` | MIT (subdir) | Mac device mode needs a private entitlement, SIP off and a kext |
| Evols/dji-goggles-bridge | `72c5f1d` | CC-BY-4.0 | G3 and FPV Goggles V2; explicitly not Goggles 2 |
| goggles-bridge issue #60 | — | — | Open request for video out, no answers |

No code was copied from upstream. Captured packet bytes were used only as test data, with attribution.

### 5.2 macOS USB device mode (Apple documentation)

| API | What Apple documents | Mac as USB device? |
|---|---|---|
| IOUSBHost | "Create host-mode user space drivers for USB devices" | No |
| USBDriverKit | Drivers for attached USB devices | No |
| **AccessoryAccess** (new, macOS 27 only) | "Manage access to connected USB accessories" | No (Mac stays host) |
| ExternalAccessory | MFi accessories over Lightning/Bluetooth | No |
| USB-C role swap / Power Delivery | No public API found | — |

There is no documented public API. That is not proof of impossibility, but the only known demo needs private Apple entitlements, SIP disabled and a kernel extension, which is outside this project's rules.

### 5.3 LogicLink header conflict, resolved

Sources disagreed on how to read the 8-byte video header. The consistent reading is `55 CC` + **16-bit port** + **32-bit length**:
- Port 22346 (`4A 57`) is video, 22345 (`49 57`) is app→goggles control, 30000 (`30 75`) is goggles→app control. This matches G2 (o3) and N3 (dji_protocol).
- A byte scan of 15,016 headers in third-eye's real G3 captures found lengths of at most 4,096, so the 16-bit and 32-bit length readings never differ in practice.

### 5.4 Other findings

- **The identity-reply layout:** third-eye's layout works on G2. The layout in o3's code doesn't match the G2 probe we captured.
- **G2's `00/82`** has no `02` flag at byte 36, unlike third-eye's G3 description.
- **USB-C↔C** *(corrected)*: in our test (one Apple cable, fw 01.13, main screen) the goggles took the host and power-source role, as upstream reported for Virtual Flight. The Mac port entered the device role, so the hardware supports it; no public API lets an app use it.

---

## 6. Conclusion

| Level | Meaning | Status |
|---|---|---|
| L0 | Sources reviewed, environment recorded | ✅ |
| L1 | Exact descriptors observed, cable behaviour documented | ✅ |
| L2 | Bounded, approved control exchanges validated | ✅ (up to registration + heartbeats) |
| L3 | Live video decoded from direct Mac USB capture | ❌ not reached |
| L4 | Sustained spectator preview | ❌ |

*(corrected)* **Direct stock-Goggles-2-to-stock-Mac live video was not achieved with the mechanisms tested.** The goggles accepted registration and kept a heartbeat session alive, but the session was not fully initialized: the version step returned `e3` (DJI: invalid command parameter) and no video subscription was sent. Documented but untested variants remain (Phase 1B §9–10). The phone path's video channel needs the receiver to be a USB device; Mac hardware supports the device role, but no public API exposes it.

### Deliberately not tried

- **Replaying the DJI Fly start-up burst (~156 requests):** bulk replay is out of bounds.
- **Simulator, settings, firmware or file commands:** out of bounds.
- **Private macOS device-mode APIs, SIP/AMFI changes, kexts:** out of bounds.
- **RNDIS network interfaces:** upstream found no video there on G2.

### Open questions

- What does `e3` mean on the version step? *(Phase 1B: DJI OSDK/PSDK define `0xE3` as invalid command parameter; applicability to goggles is inferred.)*
- Could a future goggles firmware add a PC-mode video path? Worth watching goggles-bridge issue #60 passively.

---

## 7. Suggestions

The real goal is **watching FPV together on the MacBook**. Ranked by how fast and reliably each gets there:

### Option 1: Cosmostreamer → network → Mac (recommended first)

- **What:** use the Cosmostreamer you already own to stream the goggles' video to the Mac over Wi-Fi or Ethernet. The future app receives and displays it.
- **Pros:** hardware already owned; proven product; no USB role problems; the app plan already lists it as an optional source.
- **Cons:** not the direct USB path; adds a device and possibly network latency; its stream format must be documented for the app.
- **First steps:** check its output protocol (RTSP/UDP/other), capture a short sample, decode it with `ffprobe`/`ffplay` on the Mac, and measure latency against the goggles' screen.

### Option 2: USB-gadget bridge (e.g. Raspberry Pi Zero 2 W)

- **What:** a small Linux board acts as the "phone" (Android Open Accessory device) for the goggles and forwards the H.264 stream to the Mac over the network.
- **Pros:** open source; proven upstream with G2 (o3-usb-decoder); reuses our LogicLink parser and registration knowledge; cheap.
- **Cons:** proven only with an **O3** air unit, so the **O4 Pro needs its own validation**; extra hardware and power; the network hop adds latency.
- **First steps:** reproduce o3-usb-decoder on a Pi with your G2 + O4 Pro, then add a network sender.

### Option 3: Stop here

Keep the Phase 1 tooling (`fpv_probe`) and findings for later, and move to app work with a non-direct source.

**Suggested path:** start with Option 1 to get a working spectator setup quickly. Optionally explore Option 2 later as an open, self-built alternative. Both need a scope change from "direct USB only".

---

## 8. Deliverables

| Path | Content |
|---|---|
| `README.md` | Project status and first bench session guide |
| `docs/research/source-index.md` | Pinned sources, licenses, cited passages |
| `docs/research/experiment-log.md` | Hypotheses, environment, every run with commands and results |
| `docs/research/logiclink-and-registration.md` | Framing resolution, H2b review, stage A/B results |
| `docs/research/phase1-conclusion.md` | Short conclusion |
| `docs/research/phase1-report.md` | This report |
| `research/dji/fpv_probe/` | Discovery, DUML codec, LogicLink parser, H1/stage A/stage B tools |
| `research/dji/tests/` | **137 offline tests** after Phase 1B (all pass except 1 optional trace scan, skipped without its env var) |
| `scripts/capture_usb_state.sh` | Read-only USB/network snapshot per scenario |

### Reproduce

```sh
# offline tests
cd research/dji && PYTHONPATH=.:tests .venv/bin/python -m unittest discover -s tests

# read-only discovery (goggles via USB-A→C, DJI Assistant closed)
.venv/bin/python -m fpv_probe discover --libusb /opt/homebrew/lib/libusb-1.0.dylib

# dry runs (print exact bytes, no USB access)
.venv/bin/python -m fpv_probe handshake
.venv/bin/python -m fpv_probe identity-reply
.venv/bin/python -m fpv_probe register --continue-after-version-reject
```

Nothing has been committed or published yet.
