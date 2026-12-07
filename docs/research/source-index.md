# Source index

Checked 2026-12-07, passively: GitHub API metadata and shallow read-only clones under the ignored `.upstream/` directory. No issues, comments or contact. All facts below are **upstream reports**, not local observations, unless marked otherwise. Line numbers refer to the pinned commit.

To reproduce a clone: `git init X && git -C X fetch --depth 1 https://github.com/<repo>.git <sha> && git -C X checkout FETCH_HEAD`.

## Pinned sources

| Source | Commit (date) | License | Hardware / model | USB roles | Video direction | Relevance |
|---|---|---|---|---|---|---|
| [Ammaar-Alam/goggles-bridge](https://github.com/Ammaar-Alam/goggles-bridge) | `f15306426c0ba063daec9acf4dfdcf4538f5be69` (2026-11-30, release 0.3.2) | GPL-3.0 | **DJI Goggles 2** (ZV900), fw 01.11 / 01.12 / 01.14. Goggles 3 tested negative | PC/Mac = host, goggles = device (`2ca3:0020`) | **PC → goggles** (desktop *into* lenses). Not aircraft output | Only source with G2 + macOS host-mode results. MI04 control transport, DUML V1, cable behaviour |
| [Issue #60](https://github.com/Ammaar-Alam/goggles-bridge/issues/60) | Open, created 2026-12-03, no body, 0 comments, no labels | n/a | Request about G2 video out + Integra analog | n/a | n/a | A request, no information. Re-check passively later |
| [dr00min/o3-usb-decoder](https://github.com/dr00min/o3-usb-decoder) | `64c5801ef0201a7a6070332df42e77d208fe10b2` (2026-08-31) | MIT + NOTICE (no DJI material, attribution) | **DJI Goggles 2 + O3 Air Unit**, Pi 4B. Goggles fw not stated. Integra/G3/N3/O4 untested | **Goggles = host**, Pi = AOA gadget (`18d1:4ee0` → `18d1:2d01`, raw-gadget) | **Goggles → Pi** (aircraft live view) | Only proven G2 aircraft-video output. Proves the session, not a Mac path |
| [samuelsadok/dji_protocol](https://github.com/samuelsadok/dji_protocol) | `50c71b65fdb6825783f724e5cd3c1f09c2aa88ce` (2025-07-03) | **None found** (no LICENSE, no notice). Treat as all-rights-reserved: read, do not copy | Goggles N3 (+O4 Air Unit Pro), Mavic Pro RC. **G2 never mentioned** | DJI device host → Apple `0x51` request → roles swap → PC host of `2ca3:1002` | Device → host (after role swap) | MFi role-reversal mechanism, LogicLink framing (older u16 length variant) |
| [wllm-rbnt/third-eye](https://github.com/wllm-rbnt/third-eye) | `cce8d4b278463b8ea7a13f8615da61ec9ca07577` (2026-10-04) | MIT | **DJI Goggles 3** only, Pi 4B. G2/Integra untested | AOA: goggles host, Linux gadget. iOS: Linux poses as iPhone gadget, then becomes host of `2ca3:1002` | Goggles → Linux | Most detailed AOA/iAP2/registration documentation. States laptop cannot do it |
| [shinyquagsire23/macos_usb_gadget_poc](https://github.com/shinyquagsire23/macos_usb_gadget_poc) | `c8349b449a2171c1b5b7c59b882728b130fc6b88` (2022-05-04) | MIT for `usbgadget/` (`usbgadget/LICENSE`). Root has no license | 2021 MacBook Pro, macOS 12 | Mac as USB *device* via private IOUSBDeviceFamily | n/a (HID keyboard demo) | Shows Mac device mode needs a private entitlement + SIP off + kext. **Not executable under our rules** |
| [Evols/dji-goggles-bridge](https://github.com/Evols/dji-goggles-bridge) | `72c5f1d3e6d05f6e41b04b3c18e642ee8879597c` (2026-10-14) | CC-BY-4.0 (changed from MIT in that commit) | **Goggles 3** (RNDIS/UDP) and **DJI FPV Goggles V2** (`2ca3:001f`). States DJI Goggles 2 is **not supported** | Computer = host, goggles = device | Goggles → computer | Proves a host-mode video path exists on **G3** (RNDIS, Share Live View). Not G2 evidence |
| [o-gs/dji-firmware-tools](https://github.com/o-gs/dji-firmware-tools) | `962a13c13c202f38ce3ca63f752c6db81429ed60` (2026-11-29) | GPL-3.0 | Many DJI products. ZV900 key unavailable (per goggles-bridge) | n/a | n/a | DUML dissector reference only. Not cloned, not executed |

## Key paths and verified passages

### goggles-bridge (G2, macOS host, video input)
- `docs/PROTOCOL.md:23` — `2ca3:0020`, MI04 `ff/43/01`, OUT `0x04`, IN `0x85`, 512 B. Leaves configuration unchanged.
- `docs/PROTOCOL.md:27` — macOS libusb claims MI04 with no driver. macOS binds only MI02 (mass storage). In Virtual Flight, USB-C↔C makes the goggles host and the Mac port a device, so a USB-A↔C cable is needed.
- `docs/PROTOCOL.md:31-39` — PC source `10/1`. Heartbeat `00/00` → `28/0`, identity `00/ff` → `28/1`, simulator `0b/1a`. Heartbeat and identity are answered outside Virtual Flight.
- `docs/research/EXPERIMENTS.md:162-169` — macOS 27.0, M2 Pro, libusb 1.0.30, PyUSB 1.3.1. USB-C↔C: Mac port data role Device, nothing enumerated. USB-A↔C via adapter: `2ca3:0020` high speed, 8 interfaces.
- `docs/research/EXPERIMENTS.md:55-71` — transport table. Mobile V2 video on MI04 black. MI03 video write timed out. **MI05–MI07 never tested**. Mobile source address `2/0` got no replies on PC USB.
- `docs/research/EXPERIMENTS.md:224`, `STEREO.md:84` — over ~43 min, the goggles sent only five packet types on MI04: heartbeat, identity, simulator replies, **`00/81` advertisements**, `09/43` status push. No video was ever observed *from* the goggles (none was requested).
- `docs/research/MOBILE_PROTOCOL.md:11-16,71-73` — mobile app uses AOA `DJI / com.dji.logiclink`. LogicLink prefix `<HHI>`: magic `0xcc55`, channel `0x574a` (video) / `0x5749` (command), u32 length.
- `docs/research/MOBILE_PROTOCOL.md:27-45` — DUML V1 layout. CRC8 seed `0x77`, CRC16 seed `0x3692` (`:67`).
- `docs/research/GOGGLES3.md:79-105` — Goggles 3 "OTG wired connection" stays a USB device in PC mode. Phone-requested role swaps failed.
- `docs/research/OPEN_QUESTIONS.md:37` — iOS `EASession` relay idea is unverified and would need a phone.
- `tests/fixtures/usb-configuration.json` — G2 configuration descriptor (Windows, Virtual Flight waiting screen). Decoded locally: MI00 `e0/01/03` (RNDIS, int `0x82`), MI01 `0a` (`0x81`/`0x01`), MI02 `08/06/50` (`0x83`/`0x02`), MI03–MI07 `ff/43/01` (pairs `03/84`, `04/85`, `05/86`, `06/87`, `07/88`), all 512 B bulk. **Not copied**. Our synthetic fixture is generated independently from this layout.

### o3-usb-decoder (G2 + O3, aircraft video out, Pi gadget)
- `docs/SUPPORTED_HARDWARE.md:11-16` — G2 + O3 Air Unit + Pi 4B; dwc2 `dr_mode=peripheral` + raw-gadget.
- `poc/pi_endpoint/raw_gadget.py:71-81,299-348` — AOA requests 51/52/53. Gadget `18d1:4ee0` → `18d1:2d01`, one `ff/ff/00` interface, bulk `0x01`/`0x81`.
- `poc/pi_endpoint/aoa_transport.py:15-23` — accessory strings `DJI`, `com.dji.logiclink`, `DJI glass`, `v0.0.0.0`, …
- `poc/pi_endpoint/gold_app_seq.py:1-4,41-42` — DJI Fly→goggles DUML requests, from a MITM capture. Includes **`00/88` from `2/0` to `28/1`**: payload `17 00 00 23 00 'APP' … 02` and a `1d …` version request (`"1.15."`).
- `poc/pi_endpoint/aoa_transport.py:59-74` — the app answers goggles requests `00/81`, `00/82`, `00/88` with captured replies.
- `analysis/video_deframe.py:5-19,116-218` — video: `55 CC 4A 57` + **u32 LE payload length** (header excluded) + H.264 Annex-B. Frames span URBs. Control shares the pipe with magic `55 CC 30 75`.
- `docs/protocol_notes.md:98-115` — **G2 PC mode, read-only listen (interfaces claimed, no writes):** MI04 IN emits a 14-byte heartbeat ~2 Hz. MI03/05/06/07 silent in 6 s.
- `docs/protocol_notes.md:573-581` — author **inference**: a host-only laptop "can never receive the O3 feed". Based on probing plus Cosmostreamer DIY docs. Not a test of any command on MI04.
- Measured ~50 fps, ~5–10 Mbit/s (sources disagree; see `SESSION_2026-07-13_night_bitrate.md:19-22` vs `pi_endpoint/README.md:117`).

### dji_protocol (N3/Mavic, MFi role reversal)
- `usb_mobile_protocol.md:29-36` — N3 goggles and Mavic Pro RC verified. Aircraft/air units do not support the MFi handshake.
- `usb_mobile_protocol.md:40-55` — the DJI device (host) recognises iPhone **by VID:PID `05ac:12a8`**, sends vendor request `0x40/0x51`, roles swap, and the device reappears as `2ca3:1002`.
- `usb_mobile_protocol.md:104-117` — LogicLink on N3: `55 CC`, port u16, **length u16**, `00 00`. Several packets per transfer.
- `usb_mobile_protocol.md:144-160` — video needs two DUML packets ("camcap_common" `0x99`, "APP" `0x88`) every 5 s.
- `usb_mobile_protocol.md:169-210` — spoofing on a PC needs a Cynthion/Facedancer. The author says it creates "illegal conditions on the bus".
- `lsusb/lsusb_dji-goggles-n3_pc.txt` vs `_mfi.txt` — N3 PC mode matches the G2 interface layout. The MFi mode is a different 2-interface device.

### third-eye (G3)
- `PROTOCOL.md:315-325` — "The MFi identity cannot be reached by plugging the goggles into a laptop".
- `PROTOCOL.md:617-655` — LogicLink: `55 CC`, channel u8 (`0x4A` video, `0x49` DUML), version `0x57`, u32 LE length. One packet per USB transfer.
- `PROTOCOL.md:882-938` — registration: two `00/88` requests from `mobile_app.0` to `0x3C` (= type 28 / id 1). Accepted reply `18 00 00 00`. Then a `19 00` heartbeat every second. Same payload pattern as the G2 capture above.
- `README.md:107-117`, `pryer/cli.py:805-808` — requires a UDC. "A desktop/laptop PC cannot do this".
- `PROTOCOL.md:311-313,521-533` — the goggles hold the MFi coprocessor. The phone side only verifies, and third-eye skips verification.

### Evols/dji-goggles-bridge
- `README.md:70`, `src/goggles_v2.py:1-4` — explicitly not DJI Goggles 2. `goggles_v2` = DJI FPV Goggles V2 (`2ca3:001f`).
- `PROTOCOL.md:27-111` — G3 RNDIS/UDP live view (`192.168.60.2:9003`), userspace RNDIS on macOS over libusb. Needs G3 "OTG Wired Connection" and "Share Liveview". **G3 only**.

## Framing disagreement to keep in mind
All sources agree on bytes `55 CC 4A 57` for G2/G3 video. They differ on the interpretation: u16 channel `0x574a` (goggles-bridge), u8 channel + u8 version `0x57` (third-eye), or a fixed 4-byte magic (o3). The length field is u32 LE on G2/G3 (o3, third-eye, goggles-bridge) but **u16 + `00 00` on N3** (dji_protocol). The two readings agree only for lengths < 65536. Any parser must take the source/version as a parameter and bound lengths.

## Not reviewed / inaccessible
- Cosmostreamer: closed source. Its DIY docs are cited second-hand by o3-usb-decoder. Not read here.
- Apple developer documentation: fetched 2026-12-07 via `developer.apple.com/tutorials/data/documentation/{iousbhost,usbdriverkit,accessoryaccess,accessoryaccess/aausbaccessorymanager,externalaccessory}.json` (abstracts + platform lists verified directly). Summary in experiment-log.md H3. Apple open-source `IOUSBDeviceControllerLib.h` (IOKitUser-502) returned HTTP 404 and was not reviewed.
- o-gs/dji-firmware-tools: metadata only. Not cloned, nothing executed.

## Added in Phase 1B (2026-12-07)

| Source | Revision | License | Use |
|---|---|---|---|
| [o-gs/dji-firmware-tools](https://github.com/o-gs/dji-firmware-tools) | `962a13c13c202f38ce3ca63f752c6db81429ed60` (cloned, ignored) | GPL-3.0 | DUML ack types (`dji-dumlv1-proto.lua:61-65`), command names; no goggles result-code table |
| [DJI OSDK ErrorCode](https://developer.dji.com/onboard-api-reference/classDJI_1_1OSDK_1_1ErrorCode.html) | fetched 2026-12-07 | DJI docs | `DJI_CMD_RETURN_CODE`: `0xE3` INVALID_COMMAND_PARAMETER, `0xE4` UNSUPPORTED_COMMAND_IN_CUR_STATE |
| [dji-sdk/Payload-SDK](https://github.com/dji-sdk/Payload-SDK) `psdk_lib/include/dji_error.h` | `f3938d881e1628fc9a12e1b982b77060b9006311` | NOASSERTION (read only) | raw codes `0xE0/E3/E4/DF/D6` |
| [DJI Goggles 2 Release Notes U11](https://dl.djicdn.com/downloads/DJI_Goggles_2/Release_Note/U11/DJI_Goggles_2_Release_Notes_U11_EN.pdf) | v01.08–v01.11 | DJI | fw ↔ DJI Fly version pairing; v01.11 added O4 / O4 Pro support |
| **[DJI Goggles 2 Release Notes, 2026-10-20 edition](https://terra-1-g.djicdn.com/6189933d30024fc1b331bffe4fe41837/goggles-2/RN/20261020/DJI_Goggles_2_Release_Notes_EN.pdf)** | 12 pp., SHA-256 `5fae569c…94bcf`, pp. 1–4 read 2026-12-07 | DJI | **Primary.** v01.14 ↔ Fly 1.21.16 (2026-10-20); **v01.13 ↔ 1.21.4 (2026-07-02)**; v01.12 ↔ 1.16.0 (INAV OSD with O4); v01.11 ↔ 1.15.8 (O4 / O4 Pro support) |
| DJI community forum [tid 334784](https://bbs.dji.com/pro/detail?tid=334784) | via search summary | — | secondary, superseded by the primary notes |
| [DroneDJ 2026-10-23](https://dronedj.com/2026/10/23/dji-fpv-goggle-firmware-update/) | — | — | v01.14 ↔ DJI Fly 1.21.16 (third-party) |
| [jakub-nev/dji-goggles2-usb-stream](https://github.com/jakub-nev/dji-goggles2-usb-stream) | `49d1caa5a29c` (2026-12-07) | GPL-3.0 | G2 input-direction only; no video-out content |
| Evols/dji-goggles-bridge (existing pin `72c5f1d`) | — | CC-BY-4.0 | RNDIS/UDP 9003 session reviewed in detail (`PROTOCOL.md:20-232`, `src/rndis.py`, `src/goggles_3.py`) |
