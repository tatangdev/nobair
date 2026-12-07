# Phase 1B: session failure analysis

Date: 2026-12-07. **Source-only.** No hardware was touched for this document. It builds on the Phase 1 runs in `experiment-log.md` (H1, stage A, B, B2, B3a, B3b, B4) and on independent leads supplied by the user mid-investigation.

Evidence labels:
- **OBS-LOCAL**: our hardware.
- **UPSTREAM**: a pinned source.
- **DJI-PUB**: public DJI material.
- **CROSS-MODEL**: other goggles or air unit.
- **INFERENCE**: mine.

## 0. Summary

Phase 1 did **not** rule out direct USB. The version step was rejected with `0xE3`, so the session never reached the state in which the mobile app receives video. Phase 1B findings:

1. **`0xE3` is a DJI command return code meaning "invalid command parameter"** (DJI OSDK and PSDK). Our reply is a CRC-valid, seq-matched, 1-byte result code, not an opcode byte. A state or timing problem would more likely give `0xE4` ("unsupported in current state"). Whether the SDK table applies to goggles firmware is not proven.
2. **Our transmitted version frames are byte-identical to both reference payloads.** The parameter that differs is the **version value**. DJI's official release notes pair our goggles firmware **01.13 with DJI Fly 1.21.4**; both strings we sent (`1.15.`, `1.21.1`) are older. Whether the USB protocol *enforces* that pairing is a hypothesis.
3. **A video subscription was never sent.** G2 + O3 needed camera subscription `02/EB` (+ `02/E8`) per o3; N3 + **O4 Air Unit Pro** needs `00/99 "camcap_common"` + register. Their semantics and expected replies are only partly documented.
4. **RNDIS is promoted to a separate hypothesis.** Evols' hardware-validated macOS userspace RNDIS receiver (G3) uses the same `2ca3:0020` MI00/MI01 layout as our G2. The earlier G2 negative never addressed UDP 9003. G2 support for the required "share live view" service is unknown.

**Recommendation:**
- **GO for one final, bounded bench session with two independent tracks**, each separately approved:
  - **DUML track (B5):** version value first.
  - **RNDIS track (R1):** link + single handshake.
- Before R1, do a zero-risk menu check.
- **Park direct USB if neither track yields video-like data** (§11).
- Start the Cosmostreamer source path for the Swift app now, in parallel.

---

## 1. Error `0xE3`

### 1.1 Is our `e3` an acknowledgement status? Yes

Byte-exact fixtures are in `research/dji/tests/test_phase1b_fixtures.py`, taken from `captures/20261207-110611/8-H2bB-result.json` and `14-H2bB3b-result.json`:

| | Bytes | Decoded |
|---|---|---|
| Our version request (B) | `551c041b2a3c02004000881d000100000000010600312e31352eaad8` | `10/1`→`28/1`, `00/88`, seq 2, ack 2 |
| Reply | `550e04663c2a0200c00088e3aca9` | `28/1`→`10/1`, `00/88`, **response**, seq 2, ack 2, payload **`e3`** (1 byte), CRC8/16 valid |
| Register reply, for contrast | `551104923c2a0100c00088180000002738` | payload `18 00 00 00`: opcode echo (`17`→`18`) |

- dji-firmware-tools defines ack type 2 as "ACK After Exec — Acknowledge and return result code" (`comm_dissector/wireshark/dji-dumlv1-proto.lua:61-65` @ `962a13c`).
- Successful `00/88` replies start with an opcode echo: `18…` (OBS-LOCAL), `1d 00 00 00` (third-eye `PROTOCOL.md:882-938`, G3), `1a…` (o3, G2). A bare `e3` breaks that pattern, so it is a **result code**, not a `00/88` operation byte. Pinned by `test_e3_is_a_matched_single_byte_result_code`.

### 1.2 What `e3` means in DJI's published code tables (DJI-PUB)

| Code | DJI OSDK `DJI_CMD_RETURN_CODE` | DJI PSDK `dji_error.h` raw codes |
|---|---|---|
| `0xD4` | INVALID_REQUEST_PARAMETER | system INVALID_REQUEST_PARAMETER |
| `0xD6` | EXCEEDED_INPUT_TIME_LIMIT | camera EXCEEDED_INPUT_TIME_LIMIT |
| `0xDF` | — | camera/gimbal NOT_FOUND |
| `0xE0` | UNSUPPORTED_COMMAND | system NONSUPPORT; camera/gimbal UNSUPPORTED_COMMAND |
| **`0xE3`** | **INVALID_COMMAND_PARAMETER** ("Invalid parameter for the command") | system INVALID_PARAMETER; camera/gimbal INVALID_COMMAND_PARAMETER |
| `0xE4` | UNSUPPORTED_COMMAND_IN_CUR_STATE | system NONSUPPORT_IN_CURRENT_STATE |

Sources:
- [OSDK ErrorCode reference](https://developer.dji.com/onboard-api-reference/classDJI_1_1OSDK_1_1ErrorCode.html), fetched 2026-12-07.
- [dji-sdk/Payload-SDK `psdk_lib/include/dji_error.h`](https://github.com/dji-sdk/Payload-SDK/blob/f3938d881e1628fc9a12e1b982b77060b9006311/psdk_lib/include/dji_error.h) @ `f3938d8`, lines 685-697 and 865-931. License NOASSERTION; read only, nothing copied.

Consistency with goggles observations (UPSTREAM goggles-bridge, OBS-LOCAL):

| Observed | Context | Fits table? |
|---|---|---|
| `e0` | simulator outside Virtual Flight; identity to non-`28/1` modules (G3) | yes: unsupported |
| `df` | log index request **without preparation step** | yes: not found |
| `d6` | file read `/system/bin/dji_glasses` | unclear |
| `e3` | file read `/blackbox/info/` (a directory) | yes: invalid parameter |
| `e3` | our `00/88` version, both payloads | **parameter rejected** |

**Caveat:** OSDK/PSDK are aircraft/payload SDKs. Applying their tables to Goggles 2 firmware is an INFERENCE supported by the consistency above, not a proof.

---

## 2. Version serialization audit

All transmitted frames were decoded from the run results and checked against the references. Pinned by `test_phase1b_fixtures.py`.

| Property | B / B2 / B3a | B3b | Reference | Match |
|---|---|---|---|---|
| Payload | `1d000100000000010600312e31352e` | `1d000100000000010700312e32312e31` | G2 capture `gold_app_seq.py:42`; G3 `third-eye pryer/app.py:121-142` | **byte-identical** |
| Fields | op `1d`, f1 0, f2 1 (u32le), f3 `0x0100` | same | both | yes |
| Declared length vs chars | 6 / 5 | 7 / 6 | `len(chars)+1`, NUL not sent (both) | yes |
| Frame length / CRC | 28 B / valid | 29 B / valid | — | yes |
| Source / dest | `10/1` → `28/1` | same | mobile `2/0` (unreachable on USB, B4) | address accepted for register |
| Ack / seq | 2 / 2 (register seq 1) | same | ack 2 | yes |
| Gap register → version | 0.50–0.51 s, after the register reply | same | third-eye: back-to-back without waiting (`pryer/app.py:187-193, 274-283`); G2 capture: 10 ms | **differs** |

**Conclusion:** serialization, framing, routing, ack policy and CRCs are correct. Only the **version value** and the **timing** differ from the working references. With `e3` = invalid parameter, the value is the stronger suspect.

DJI-published app pairing (DJI-PUB, **primary source**: [DJI Goggles 2 Release Notes, 2026-10-20 edition](https://terra-1-g.djicdn.com/6189933d30024fc1b331bffe4fe41837/goggles-2/RN/20261020/DJI_Goggles_2_Release_Notes_EN.pdf), 12 pages, SHA-256 `5fae569cf7d8db9df42c89e3f1cc25b3ecf244d2dd08aefb191efbe8ed294bcf`, pages 1–4 read 2026-12-07; first located by the user):

| Firmware | Date | DJI Fly | Notes |
|---|---|---|---|
| v01.14.0000 | 2026-10-20 | 1.21.16 | minor bug fixes |
| **v01.13.0000 (ours)** | **2026-07-02** | **1.21.4** | minor bug fixes |
| v01.12.0000 | 2025-03-06 | 1.16.0 | INAV OSD with O4 / O4 Pro |
| v01.11.0000 | 2025-01-09 | 1.15.8 | **added O4 Air Unit / O4 Pro support** |

Earlier secondary sources (DJI forum tid 334784, DroneDJ 2026-10-23, the older U11 PDF) agree and are superseded by this edition. The pairing tells which app version DJI ships for the firmware. **Enforcement of that version over USB remains a hypothesis (H-V).**
- The G2 capture's `"1.15."` matches the v01.11 era, so it was probably captured on older goggles firmware (o3 does not state theirs).

---

## 3. Missing video subscription

### 3.1 N3 + O4 Air Unit Pro (dji_protocol, CROSS-MODEL)
`usb_mobile_protocol.md:144-166` @ `50c71b6`. Both frames rebuild **CRC-valid** under our codec (the table's last 2 bytes per row are not part of the frames):

| # | Frame | Meaning |
|---|---|---|
| 1 | `00/99` `2/0`→`8/1`, ack 2, 32 B: `02 02 00 00 d5 07 00 00 00 00 00 13 00 0d 00 "camcap_common" 00 00 00 00` | named-topic get/subscribe (third-eye `PROTOCOL.md:847`, `pryer/app.py:48`). Byte 4 (`d5`) increments per send (dji_protocol) |
| 2 | `00/88` `2/0`→`28/1`, `17 0000 2300 "APP"…02` | **identical to our accepted register** |

- "Replaying these packets 1:1 starts the video stream… stops after 11 seconds… both at 5 s interval keeps it going. (Replaying only one of them does not keep the stream going.)" **No version message.**
- Expected reply to `00/99`: **not documented**.
- G2 got O4 Air Unit / O4 Pro support in v01.11 (DJI-PUB), so our goggles run O4-capable firmware.

### 3.2 G2 + O3 camera subscriptions `02/EB`, `02/E8` (o3, UPSTREAM)

| Command | Dest | Payloads | What o3 says |
|---|---|---|---|
| `02/EB` | `1/0` (camera) | `00ff03112700000a0002000800d107`, `00ffaf112700000a00030008007517d107` (byte 2 rotates) | "subscribe/keepalive" (`protocol_notes.md:37`). **Dropping the periodic `02/EB` stopped the stream** (`protocol_notes.md:740-743`, observed). Video arming needed "the real burst (CAMERA cs=2/0xeb+0xe8 subscribes)" (`:757-759`, author inference) |
| `02/E8` | `1/0` | empty | "camera keepalive (~2 Hz), not a config SET" (`:38`) |

- dji-firmware-tools names neither (`dji-dumlv1-camera.lua` has no `0xeb`/`0xe8` entries). Field semantics and **expected replies are undocumented**. o3 ships no responses.
- The destination `1/0` is the aircraft-side camera. Commands there reach the air unit, not just the goggles.
- **Verdict:** not reviewable to the standard you set ("semantics and expected responses reviewed"). **Not proposed for transmission.** `00/99 camcap_common` has better documentation (exact bytes, documented effect on an O4 Pro system) but still no documented reply. It goes into B5c with its own approval.

---

## 4. G2 + O3 vs G2 + O4 Pro

| | G2 + O3 (o3) | N3 + O4 Pro (dji_protocol) | G3 (third-eye) | **Our G2 + O4 Pro (PC mode)** |
|---|---|---|---|---|
| Registration `00/88 17…` | yes | yes | yes | **accepted** |
| Version `00/88 1d…` | `"1.15."` | none | `"1.21.1"` → accepted | **`e3`** (both strings) |
| Video subscription | `02/EB` + `02/E8` to camera `1/0` | `00/99 camcap_common` to `8/1` | none needed (claimed) | **never sent** |
| Keep-alive | `19 00` answers + periodic subscribe; ~40 s watchdog (o3 claim) | both msgs every 5 s | `19 00` answers | `19 00` answered 15 s |

The start requirements differ per goggles/air-unit generation. No source covers G2 + O4 Pro.

---

## 5. Can anything move G2 from PC mode into mobile video mode?

| Mechanism | Documented for | Applies to stock Mac + G2? |
|---|---|---|
| AOA (51/52/53) | G2, G3 | needs Mac as USB device → no public API |
| Apple `0x51` role swap | N3, G3 | sent by goggles to an iPhone-like device → same |
| USB PD data-role swap | — | G3 rejected phone requests; no public macOS API |
| G3 settings "OTG Wired Connection" + "Share Liveview to Mobile Device via Wi-Fi" | **G3** (goggles-bridge `GOGGLES3.md:79-105`, Evols `README.md:79-82`) | G3 stays a USB device and serves RNDIS/UDP video. **Unknown on G2** |
| A host-initiated DUML command | none found | — |

No documented host-initiated command switches G2 into the mobile transport. The only PC-mode-compatible video path documented anywhere is G3's RNDIS/UDP service (§6).

---

## 6. RNDIS / UDP 9003: separate hypothesis

### 6.1 Evols implementation review (`Evols/dji-goggles-bridge` @ `72c5f1d`, CC-BY-4.0)

| Layer | Behaviour (`PROTOCOL.md:20-232`, `src/rndis.py`, `src/goggles_3.py`) |
|---|---|
| USB | `2ca3:0020` cfg 1. Interface 0 `e0/01/03` int IN `82`; interface 1 `0a` bulk IN `81` / OUT `01`. Found via class + CDC Union descriptors. **Claims only these two.** No reset, no set-configuration (`rndis.py:105` comment). One `SET_INTERFACE` alt 0 on the data interface (`rndis.py` ~line 155) |
| RNDIS control | `SEND_ENCAPSULATED_COMMAND` (`21/00`) / `GET_ENCAPSULATED_RESPONSE` (`a1/01`) on interface 0. INITIALIZE (v1.0, 65536) → query MAC `01010102`, max frame `00010106` → set packet filter `0001010e` = `9` → keepalive every 3 s → HALT on close |
| Data | 44-byte `REMOTE_NDIS_PACKET_MSG`. Tolerate one extra USB termination byte. Pad zero byte on full-packet OUT |
| Net stack | Ethernet + ARP + IPv4/UDP only. Host `192.168.60.1:12346`, goggles `192.168.60.2:9003`. **No OS interface**, no DHCP/TCP |
| DJI session | 8-byte header (len\|0x8000, session, seq, type, XOR). Type-0 handshake 48 B = header + seed + 38 opaque bytes `64 00 64 00 c0 05 14 00 00 64 00 00 01 90 01 c0 05 14 00 00 64 00 14 00 64 00 c0 05 14 00 00 64 00 01 01 04 01 02` (`goggles_3.py:30-33`). Resent each second until reply. Then type-1 state, type-2 video fragments, type-3 control. Host sends 30-byte type-6/type-4 ACKs |
| Validation | macOS, Goggles 3, 2026-10-12: 591 frames in 12 s; later 6002 frames in 2 min |
| **Gating** | "Wi-Fi sharing must be enabled… without sharing, this device **replied to the handshake and sent type-1 status packets but no type-2 video**" |

### 6.2 Relevance to our G2
- Descriptor match (OBS-LOCAL scenario 3: MI00 `e0/01/03` int `0x82`, MI01 `0a` `0x81`/`0x01`) shows the **same RNDIS function**, not the same services.
- G2 + O3 on Linux (o3 `protocol_notes.md:168-185, 968-985`, firmware unstated) got RNDIS up at `192.168.60.2`: TCP 21/1415/8901–8904, no video. The UDP top-100 scan reported 72 ports "open|filtered (no response)". **UDP 9003 was never addressed with the 48-byte handshake.** A client-initiated protocol would not answer a scan probe, so the negative does not cover it. Our firmware (01.13 + O4 Pro) is also different.
- On our Mac, MI00/MI01 created no network interface (OBS-LOCAL), so a userspace stack is needed. That matches Evols' design.
- **Do not confuse:** "Share Liveview to Mobile Device via Wi-Fi" (G3 mobile sharing) is not the audience/broadcast feature. Neither is documented for G2 in the reviewed notes (up to v01.11).
- **Prerequisite check (zero risk, no USB):** the user looks through G2 01.13 menus for "OTG Wired Connection", "Share Liveview" or similar, and reports them. **Changing any such setting needs separate approval.**

---

## 7. macOS device mode: three separate layers

| Layer | Status | Evidence |
|---|---|---|
| Hardware / port controller | **Capable** | OBS-LOCAL scenario 2: port `DataRoleDescription="Device"`, 480 Mbps link with the goggles as host |
| Operating system | Internal device-mode support exists | 2022 PoC (`macos_usb_gadget_poc/README.md:3-18`); unexplained `USB PID 0x0b73` on our port in device role |
| Public developer API | **None documented** | IOUSBHost, USBDriverKit, AccessoryAccess (macOS 27): host-side. ExternalAccessory: Apple device as host |

Phase 1's "a Mac can't act as a USB device" was too broad. Correct: **the hardware and OS can; no public API lets an app define what the Mac presents.** Using it would require private entitlements or reduced security. That is out of scope.

---

## 8. Upstream and community review (passive)

| Item | Status 2026-12-07 |
|---|---|
| goggles-bridge | HEAD unchanged (`f153064`); issue #60 still 0 comments; #58–#62 input-side |
| o3-usb-decoder, third-eye | unchanged since pin |
| `jakub-nev/dji-goggles2-usb-stream` (new, GPL-3.0) | PC → goggles via Virtual Flight (input only) |
| dji-firmware-tools `962a13c` | no goggles result-code table; General `0x81/0x82/0x88/0x99` and camera `0xEB/0xE8` unnamed |
| GitHub code search | no relevant hits for DUML `0xE3`/result codes/logiclink |

No posts, comments or contact.

---

## 9. Hypotheses, ranked by evidence

| Rank | Hypothesis | For | Against | Test |
|---|---|---|---|---|
| 1 | **H-V: version value too old for fw 01.13** | `e3` = invalid parameter (DJI tables); payload otherwise byte-identical to working refs; DJI's official notes pair 01.13 with Fly 1.21.4 | enforcement over USB unproven; table applicability inferred | **B5a** |
| 2 | **H-R: G2 has a gated RNDIS/UDP 9003 live-view service** | identical RNDIS function; G3 service hardware-validated on macOS; G2 negative never tested 9003 | no G2 source mentions it; setting may not exist on G2 | **R1** (after menu check) |
| 3 | **H-S: a video subscription is required** (`00/99 camcap_common` for O4 Pro; `02/EB` for O3) | documented on N3 + O4 Pro and G2 + O3 | replies undocumented; `02/EB` semantics unknown; goes to air-unit modules | **B5c** (`00/99` only) |
| 4 | **H-X: PC mode has no video path** even with a complete session | mobile video is a separate LogicLink port; all vendor INs silent | never tested with version accepted | follows from B5 outcomes |
| 5 | **H-T: version must immediately follow register** | both refs do it | `e3` (parameter) rather than `e4` (state) argues against | **B5b** only if B5a fails |
| 6 | H-M: Mac as USB device | hardware capable | no public API; out of scope | blocked |

**Justify a final hardware experiment:** H-V (B5a), H-R (R1, conditional on the menu check), H-S via `00/99` (B5c, conditional). H-T only as a cheap fallback. H-X is decided by their outcomes. H-M is not justified.

---

## 10. Proposed bounded experiments (each needs separate approval)

Common to all runs:
- Existing preflight (no DJI Assistant, one `2ca3:0020`, MI04 matches), live view on, O4 Pro cooled.
- Hard cap 25 s, write budget as stated, post-check, raw IN data to gitignored `captures/`.
- Stop immediately on disconnect, an unexpected code, or a goggles UI change.
- **No goggles settings changes. No sweeps.**

### Track 1: DUML (existing `register` tool, MI04 + passive MI03/05/06/07)

| Run | Change vs B3a | New bytes |
|---|---|---|
| **B5a** | version string **`"1.21.4"`** (third-eye layout, len 7) | `551d04df2a3c02004000881d000100000000010700312e32312e34f7b2` |
| **B5b** (only if B5a → `e3`) | B5a + register/version back-to-back (< 20 ms, no wait) | timing only |
| **B5c** (only if version accepted but no video in 15 s, or B5a/B5b both `e3`) | after register: `00/99 camcap_common` `10/1`→`8/1`, ack 2, ≤3× at 5 s, byte 4 incremented per send as documented | seq 3 example: `552d04f22a28030040009902020000d507000000000013000d0063616d6361705f636f6d6d6f6e00000000ba3d` |

Excluded: `02/EB`/`02/E8` (semantics unreviewable), the DJI Fly burst, other version strings, sender `2/0`, settings/simulator/file commands.

### Track 2: RNDIS (implemented offline 2026-12-07: `fpv_probe/rndis.py`, `fpv_probe/rndis_usb.py`, CLI `rndis --stage a|b`; written from Evols' documented protocol, CC-BY-4.0 attribution; Python 3.9 venv, PyUSB only, no driver; **not run on hardware**)

| Run | Scope | USB writes |
|---|---|---|
| **R1a: link only, ≤10 s** | claim MI00 + MI01 only. RNDIS INITIALIZE, query MAC + max frame size, set packet filter `9`, keepalive, HALT, release. Passively log Ethernet types / IPv4 / UDP-TCP port counts (headers only). Answer ARP for `192.168.60.1` only | RNDIS class control requests on MI00; ARP replies on MI01 OUT; possibly one `SET_INTERFACE` alt 0 (as Evols), to be decided in review |
| **R1b: single session attempt, ≤15 s** (only if R1a shows `192.168.60.2` alive) | ARP for `192.168.60.2`. Send the 48-byte type-0 handshake to `:9003` from `:12346`, at most 3 sends 1 s apart. If a type-0 reply arrives, send 30-byte ACKs as documented, count type-1/2/3, reassemble type-2 and scan for Annex-B | the above + ≤3 handshakes + ACKs |

R1 stop criteria:
- No ARP/IP from the goggles in R1a → stop (no service reachable).
- ICMP port-unreachable or no reply to 3 handshakes → **H-R negative** for the current settings.
- A handshake reply with only type-1 (no type-2) → report. Per Evols this is the "sharing off" signature. A settings change would need separate approval.
- Type-2 fragments → stop, report, plan a bounded decode (L3) run.

**A working network handshake or accepted command is not success.** Only decoded moving frames matching the live view count (L3).

---

## 11. Stop criteria and go / no-go

**GO** for one final session:
- Menu check first.
- **B5a** (+ B5b/B5c as gated).
- **R1a/R1b** if approved.
- Each run once.

**Park direct G2 USB research** when any of these holds:
- B5a/B5b both `e3` **and** B5c is declined or shows no video, **and** R1 is negative or not applicable.
- The version is accepted but no interface carries video-like data within 15 s (supports H-X), **and** R1 is negative.
- Any run shows behaviour outside its plan.

No further variants after this session without a new documented source. In parallel, start the Cosmostreamer → network source for the Swift app so the main project is not blocked. `fpv_probe` and all logs stay in the repo.

---

## 12. Audit of the Phase 1 report

| Phase 1 claim | Problem | Correction (applied to `phase1-report.md` / `phase1-conclusion.md`) |
|---|---|---|
| "The goggles run the full app control session with the Mac" | overclaim | "registration accepted and heartbeats kept alive; session **not fully initialized** (version rejected, no video subscription sent)" |
| "not achievable with any currently documented mechanism" | overclaim | "not achieved with the mechanisms tested; documented variants remain (Phase 1B)" |
| "Documented negative at L2" | too final | "**Inconclusive at L2**" |
| "nowhere to send the stream" / "no channel for it" | inference as fact | labelled as hypothesis H-X |
| "a C↔C cable can never give the Mac host mode" | overgeneralized | "in our test… the goggles took the host role" |
| "a Mac can't act as that device through any public API" | incomplete | add: hardware/OS capable, only public API missing |
| `e3` "meaning unknown" | superseded | DJI tables: invalid command parameter (applicability inferred) |
| Test counts, timings, bytes | verified | unchanged |

---

## 13. Sources added in Phase 1B
- DJI OSDK ErrorCode reference (developer.dji.com), fetched 2026-12-07.
- dji-sdk/Payload-SDK `f3938d881e1628fc9a12e1b982b77060b9006311` `psdk_lib/include/dji_error.h`.
- o-gs/dji-firmware-tools `962a13c13c202f38ce3ca63f752c6db81429ed60` (GPL-3.0): `dji-dumlv1-proto.lua:61-65`, `dji-dumlv1-general.lua`, `dji-dumlv1-camera.lua`.
- samuelsadok/dji_protocol `50c71b6`: `usb_mobile_protocol.md:144-166`.
- wllm-rbnt/third-eye `cce8d4b`: `PROTOCOL.md:847-938`, `pryer/app.py:1-30,48,121-142,187-193,274-283`.
- dr00min/o3-usb-decoder `64c5801`: `poc/pi_endpoint/gold_app_seq.py`, `docs/protocol_notes.md:35-38,168-185,736-762,968-985`, `captures/recon/20260703_195421_nmap_udp_192.168.60.2.txt`.
- Evols/dji-goggles-bridge `72c5f1d` (CC-BY-4.0): `PROTOCOL.md:20-232`, `src/rndis.py`, `src/goggles_3.py:20-95`, `README.md:65-82`.
- **DJI Goggles 2 Release Notes, 2026-10-20 edition (primary)**: https://terra-1-g.djicdn.com/6189933d30024fc1b331bffe4fe41837/goggles-2/RN/20261020/DJI_Goggles_2_Release_Notes_EN.pdf. Older U11 PDF, DJI forum tid 334784 and DroneDJ 2026-10-23 are secondary and consistent.

## 14. Session update (2026-12-07, after user review)

- **Primary source** for the firmware ↔ app pairing is now DJI's official release notes (2026-10-20 edition, §2). Enforcement over USB remains hypothesis H-V.
- **Git:** initial commit `9f2a558` on `main`; work continues on `research/dji-g2-final-usb`.
- **B5a / B5b** approved by the user (B5b only if B5a returns `e3`, timing change only). Dry runs ready; see `research/dji/README.md`. **B5c** prepared as a dry run only (3 frames, `d5`/`d6`/`d7` counter, stop on no reply or status ≥ `0xC0`). **Pending approval.**
- **R1a / R1b** implemented with offline tests against a simulated device (video, state-only, ICMP unreachable, silent, failure-cleanup cases). **Hardware execution pending approval.**
- **R1c** (combined MI04 registration + RNDIS session) is a **hypothesis only**. It is not implemented and not approved, and will be considered only if R1b shows the service.
- `02/EB` / `02/E8`: not sent, per instruction.
- **Menu inspection** (Settings › About, Transmission › Pilot, shortcut menu) is pending from the user. DJI documents "OTG Wired Connection" as a footage-export mode, so it is not assumed to enable live video. **No settings changes** without discussion.
- Success remains decoded moving aircraft video (L3).

### 14.1 Menu inspection result (user, 2026-12-07)
On G2 fw 01.13 there is no "OTG Wired Connection" or "Share Liveview" style setting in Settings › About, Transmission › Pilot or the shortcut menu. **H-R drops from rank 2 to rank 4.** Video over RNDIS on G3 required that sharing setting; without an equivalent on G2, R1b could at most show a handshake/type-1 response (the "sharing off" signature), which is not video. R1 stays prepared but is **low priority**. Recommend running it only if B5 gives no lead and the user still wants the cheap existence check.

## 15. Final DUML session results (OBS-LOCAL, 2026-12-07)

| Run | Change | Version reply | `00/99` | Video |
|---|---|---|---|---|
| B5a | `"1.21.4"` | **none** for ~16 s (anomaly) | — | none |
| B5b | — | not run (condition "B5a returns `e3`" not met) | — | — |
| B5c | B5a + `00/99 camcap_common` → `8/1` | **`e3`** | no reply (stopped after 1 of 3) | none |

**Hypothesis updates:**
- **H-V (version value): weakened.** `"1.21.4"`, the version DJI pairs with fw 01.13, is still rejected with `e3` (B5c). B5a's single no-reply was not reproduced.
- **H-S (`00/99` subscription): negative as tested.** `8/1` never answered `10/1` over PC USB.
- **H-T (timing): untested.** B5b's condition was not met. No evidence specifically supports it.
- **H-R (RNDIS): low** (no sharing setting on G2; §14.1).
- **H-X (PC mode has no video path): now the best-supported explanation**, still not proven.

**Verdict:** by the stop criteria in §11 (B5a/B5c negative, R1 low priority, no materially new evidence), **park direct Goggles 2 USB research**. All tooling, fixtures, logs and raw captures are preserved. Revisit only if a new public source documents a PC-mode video path, a goggles firmware change, or a G2 live-view sharing service.

## 16. Decision

**Status 2026-12-07: direct Goggles 2 USB research is PARKED** (user decision after B5c). Evidence level L2: registration accepted and app heartbeats kept alive over PC-mode MI04; version step rejected (`e3`); no video on any interface. Tooling, tests, logs and local raw captures are preserved. Revisit only on a new public source for a PC-mode video path, a goggles firmware change, or a G2 live-view sharing service.
