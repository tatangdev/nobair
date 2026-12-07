# LogicLink framing, app registration, and H2b review

Checked 2026-12-07 against the pinned commits in `source-index.md`. Labels: **G2-OBS** (upstream-observed on Goggles 2), **G3-OBS** (upstream-observed on Goggles 3), **N3-OBS**, **INFERENCE** (mine unless attributed), **UNKNOWN**. Nothing here has been observed on our hardware.

## 1. LogicLink header: conflict resolved

| Source | Model | Their reading of bytes 2–7 |
|---|---|---|
| dji_protocol `usb_mobile_protocol.md:104-127` | N3 | u16 port, u16 length, `00 00` |
| goggles-bridge `MOBILE_PROTOCOL.md:71-73` | G2 app binary (static) | `<HHI>`: magic, u16 channel, u32 length |
| third-eye `PROTOCOL.md:617-655`, `pryer/tunnel.py:11-12,62-65` | G3 | u8 channel (`0x49`/`0x4A`), u8 version `0x57`, u32 length |
| o3-usb-decoder `analysis/video_deframe.py:5-11`, `protocol_notes.md:777-778` | G2 | 4-byte magic `55 CC 4A 57` / `55 CC 49 57` / `55 CC 30 75`, u32 length |

**Resolution:** `u16le magic 0xCC55 | u16le port | u32le payload length | payload`.
- The **u16 port** reading is the only one consistent with every source. The three G2 headers seen by o3 are ports `0x574A` = 22346 (video, goggles→app), `0x5749` = 22345 (DUML, app→goggles) and `0x7530` = 30000 (DUML, goggles→app). These are exactly the three N3 ports and directions in dji_protocol (N3-OBS + G2-OBS). third-eye's "channel + constant version `0x57`" only works because port 30000 never appears in the G3 captures. It would misparse G2's `30 75` header.
- **Length:** u32 LE vs "u16 + `00 00`" can only differ at ≥ 65,536 bytes. The native mobile maximum inner video packet is 65,465 bytes (goggles-bridge `MOBILE_PROTOCOL.md:92`, static analysis). In third-eye's three G3 bus captures, a local byte scan found 15,016 headers, all with bytes 6–7 = `00 00` and a maximum length of 4,096 (G3-OBS, our scan, header shape only). Our parser reads u32, bounds it, and counts any wide length.
- Implemented in `research/dji/fpv_probe/logiclink.py`. Tests are in `tests/test_logiclink.py`: header vectors from o3/N3 docs, split/coalesced/byte-by-byte input, magic inside payload, garbage/zero-padding resync, unknown ports, oversize lengths, EOF, and buffer bounds. An optional scan over the G3 traces runs when `THIRD_EYE_TRACES` is set.

## 2. Mobile registration sequence (what actually starts video)

Transport prerequisites (mobile only): the goggles are USB host. The receiver is an AOA accessory (`18d1:2d01`, after GET_PROTOCOL / 6 strings / START, with strings `DJI`, `com.dji.logiclink`, …) or, on G3 iOS, the MFi `2ca3:1002` interface 1 alt 1. DUML frames travel inside LogicLink ports 22345/30000 (G2) or `0x49` (G3).

Addresses use DUML byte = `type | index << 5`:

| Address | Byte | Role |
|---|---|---|
| `2/0` | `0x02` | mobile app (sender of registration) |
| `28/1` | `0x3C` | registration + `19 00` heartbeat (G3 "fpga_air.1"; same `28/1` that answers identity `00/ff` on G2 PC mode) |
| `28/5` | `0xBC` | sends `00/81` "who are you" |

Sequence, as observed on real sessions:

| # | Dir | Frame | Payload | Evidence |
|---|---|---|---|---|
| 1 | gog→app | `00/81` from `28/5`, wants reply, ~1 Hz from before registration | 64-byte record: name `ZV900` (G2) / `ZV902` (G3), then two 8-byte fields `05 1c 00…` | G3-OBS (third-eye 6.3). G2-OBS: o3 gold "identity probes `ZV900` / `WM1695`" (`GOLD_ANALYSIS.txt:30-31`) |
| 2 | app→gog | response `00/81` to sender, same seq | `00` + `"APP"` padded to 32 + `00 02 00…` + `05 1c 00…` (echo), truncated to 64 B | G3-OBS (third-eye 6.5). G2-OBS (o3 `aoa_transport.py:59-74`, captured bytes) |
| 3 | gog→app | `00/82` from `28/5` | same record, `02` flag at byte 36 | G3-OBS. G2: answered in gold (o3) |
| 4 | app→gog | response `00/82` | `00` | G3-OBS, G2-OBS |
| 5 | app→gog | request `00/88` `2/0`→`28/1`, ack policy 2 | `17 0000 2300 "APP"\0×5 02` (14 B) | **G2-OBS** o3 `gold_app_seq.py:41` (`1700002300415050000000000002`). G3-OBS identical bytes |
| 6 | gog→app | response `00/88` | `18 00 00 00` = accepted | G3-OBS. G2: response not in the pinned files (UNKNOWN) |
| 7 | app→gog | request `00/88` `2/0`→`28/1`, ack 2 | `1d 00 01000000 0001 <len u16> <version, len−1 chars>` | G2-OBS `gold_app_seq.py:42`: len 6, `"1.15."`. G3-OBS: len 7, `"1.21.1"` |
| 8 | gog→app | response `00/88` | `1d 00 00 00` | G3-OBS |
| 9 | gog→app | first LogicLink port-22346 video packet, 20–40 ms after #8 | Annex-B H.264 | G3-OBS timing. G2-OBS video exists, timing not extracted |
| 10 | gog→app | `00/88` from `28/1`, payload `19 00`, 1 Hz | heartbeat | G3-OBS. G2-OBS (o3: req `19 00` → reply `1a00000000`) |
| 11 | app→gog | response | `1a 00 00 00 00` | G3-OBS, G2-OBS |

Timing (G3 handsets): registration 340–470 ms after the first identity answer. The goggles re-send an unanswered request after 194–229 ms.

### Does registration need prior session init or extra keepalives?
- **Identity (`00/81`/`00/82`) before registration:** likely required, but not proven. third-eye sends registration immediately and retries each second until accepted, pulling the retry forward once identity is answered. If identity is answered with a bare `00`, the goggles never send `00/82` (G3-OBS). o3 found 0x81/0x82 answered in the working G2 session and 0% answered in the failed bridge (G2-OBS correlation, not isolation).
- **DJI Fly start-up burst (~156 requests: `00/01`, `00/99` camcap topics, `00/4F` subscribe, …):** not needed on G3 according to third-eye ("None of them starts the video"). Its own open question admits a session with none of it has not yet run on hardware. On G2, o3 replays 6 s of it plus a 1 s "sustain" loop and claims a ~40 s watchdog. That claim is an o3 comment, not an isolated test. dji_protocol's N3 notes need `camcap_common` `0x99` + `0x88` "APP" every 5 s or video stops after 11 s (N3-OBS, different payload era). **Status for G2: UNKNOWN.** The minimal set is plausibly identity answers + registration + heartbeat replies.
- **Pre-trigger desync:** o3 found that triggering before the natural goggles-driven flow broke the session (G2-OBS). Order matters on mobile.

## 3. Mobile vs PC-mode framing — not interchangeable

| Aspect | PC mode (`2ca3:0020`, Mac/PC host) | Mobile (AOA/MFi, goggles host or role-swapped) |
|---|---|---|
| USB role at enumeration | goggles = device | goggles = host (AOA); device after `0x51` swap (MFi) |
| Pipe | MI04 bulk OUT `0x04` / IN `0x85` (other ff/43/01 MI03, MI05–07 unused/unknown) | one accessory bulk pair (AOA) or MFi if1 alt1 |
| Outer framing | **bare DUML V1**, no LogicLink | LogicLink (ports 22345/30000/22346) |
| Video container | input direction only: DUML V1 `0b/53` 978-byte chunks with 32-byte metadata (goggles-bridge) | raw Annex-B on its own port 22346, **not inside DUML** |
| Host/app address | `10/1` (Assistant/PC). `2/0` got no heartbeat replies (goggles-bridge) | `2/0` |
| Goggles unsolicited traffic | heartbeat replies, `09/43` from `14/0` ack 0, `00/81` "advertisements" (ack bits **not recorded** in pinned evidence) | `00/81`, `00/82`, `00/88 19 00`, FC telemetry, … |
| CRCs | DUML V1 CRC8 seed 0x77 / CRC16 seed 0x3692 | same DUML V1 inside the tunnel |

**Key structural point (INFERENCE):** on mobile, video is not a DUML message. It is a separate LogicLink stream. PC mode has no LogicLink multiplexer, so even an accepted registration over MI04 would need the firmware to have *some* PC-mode output path for the encoded stream: a DUML `0b/53`-like wrapping on MI04 IN, or a different vendor interface. No source shows such a path. That is the main reason H2b may fail even if `28/1` accepts the request.

## 4. H2b independent review — verdict

- **Credible and specific:** the registration bytes are identical across G2 (captured DJI Fly) and G3 (handsets). The target `28/1` is reachable from the Mac over MI04 (G2-OBS). The goggles already push `00/81` on MI04 as they do over AOA.
- **Against:** structural point above. o3's inference that PC mode carries no video. The mobile source `2/0` is not answered on PC USB. The minimal-session question is open on G2.
- **Not ready to approve yet.** Before proposing exact bytes, gather these from H1/H2a (both passive or already-documented):
  1. Our firmware version and live-link state.
  2. The exact `00/81` frames on MI04: sender, ack bits, payload. Do they *ask* for a reply in PC mode?
  3. Whether `28/1` answers anything from `10/1` besides `00/ff`. (H1 identity covers reachability only.)
- **Then, if approved separately, the smallest experiment:** (a) answer any `00/81` that asks for a reply with the documented 64-byte "APP" record, once; (b) send register `17…` from `10/1` to `28/1`, ack 2; stop unless the reply is `18 00 00 00`; (c) send version `1d…`; (d) answer `00/88 19 00` with `1a 00000000`; (e) read MI04 IN for ≤15 s, logging only command ids, lengths and counts, and scanning for Annex-B start codes / `55 CC 4A 57`. No other commands, no retries loop, no source-address sweep. If `e0`/`d6`/no reply arrives, mark H2b **negative for `10/1`**. Trying `2/0` would be a separate, explicitly approved variant.
- Any reply, including `18 00 00 00`, is **not** video success. Only decodable frames matching the live goggles view count (L3).

## 5. Update after H1 (OBS-LOCAL, 2026-12-07)

- On PC-mode MI04 our G2 (fw 01.13) sends `00/81` from `28/5` to **`10/1`** with **ack type 2** about once a second. The payload is a 64-byte record: `ZV900` in 32 bytes, then `05 1c 00…` at offset 32 and again at offset 40, then zeros. This is the same probe that starts the mobile identity exchange, so the identity state machine is present on PC MI04 too. Open question 2 of §4 is answered.
- **Reply layout discrepancy, unresolved. Do not send a reply until it is settled:**
  - third-eye's G3 builder (`pryer/app.py:155-186`): status `00`, name 32 B at 1–32, field A `00 02…` at 33–40, field B `05 1c…` at 41–48. That is the goggles' own layout shifted by the status byte.
  - o3's "byte-for-byte gold" G2 reply (`poc/pi_endpoint/aoa_transport.py:59-74`): `02` at offset 32 and `05 1c` at offsets 44–45. That fits neither simple layout, and the o3 comment itself mentions an earlier template with "051c at the wrong offset".
  - Our G2 request layout supports third-eye's offsets. The o3 bytes may come from a different app version or a transcription issue. Resolving this needs a primary source (an actual capture). Neither repo ships one, so the next H2b step should treat the `00/81` reply as unverified.
- o3 ships no raw gold capture, so the reply layout cannot be resolved offline from pinned sources (searched `captures/`, `docs/`, `analysis/`).
- Difference to watch: in o3's *failed* G2 mobile sessions the goggles sent both `00/81` (331×) and `00/82` (332×) although the app answered neither (`docs/gofly_transition_findings.md:79-82`). third-eye says that on G3, `00/82` comes only after `00/81` is answered. In our PC-mode H1 (3 s, `00/81` unanswered), **no `00/82` appeared**. Whether PC mode or our session state explains that is unknown.

## 6. Stage A result (OBS-LOCAL, 2026-12-07)

Answering one PC-mode `00/81` with the third-eye-layout "APP" record (ack 0, seq echoed, sender `10/1`) made the goggles send `00/82` about 1 ms later, matching the mobile timing third-eye reports. The G2 `00/82` record has **no** `02` at byte 36: it is byte-identical in layout to `00/81`. Next on mobile comes answering `00/82` with `00` and then the `00/88` registration to `28/1` (§2, steps 4–8). That is stage B. It needs a fresh plan, separate approval, and the O4 Pro powered and cooled, since video can only appear with a live link.

## 7. Stage B result (OBS-LOCAL, 2026-12-07)

- Identity exchange reproduced: `00/81` answered → `00/82` → answered `00`.
- **`00/88` register from `10/1` to `28/1` with the G2 DJI Fly payload was accepted (`18 00 00 00`)**, so the registration handler is reachable over PC-mode MI04.
- `00/88` version with the G2 capture payload (`1d 00 01000000 0001 0600 "1.15."`) was answered with the single byte `e3`. Candidate explanations, none tested:
  1. The o3 tuple stores a truncated version string (`"1.15."` with length 6 looks cut off).
  2. Version checks differ for source `10/1`.
  3. The goggles expect something between register and version.
  4. A minimum app version.
  third-eye's G3 payload (`… 0700 "1.21.1"`) is the only other documented form.
- Open: does an accepted registration alone change anything (heartbeat `19 00`, video) if we keep listening? The gate stopped the run 0.5 s after acceptance.

## 8. B2 result (OBS-LOCAL, 2026-12-07)

With registration accepted and the version step rejected (`e3`), the goggles behaved like a registered mobile session on control. They sent `00/88 19 00` heartbeats ~1 Hz from `28/1` (first after ~1.5 s) and accepted our `1a 00 00 00 00` replies for 15 s. MI04 carried only DUML (≤77-byte frames, ~200 B/s), no video. Two untested explanations remain, and each is a separate experiment:
- **(a) Video needs an accepted version step.** On G3, video follows the `1d` acceptance within 20–40 ms (third-eye).
- **(b) Video leaves on a different PC-mode interface** (MI03, MI05–07 IN were never read while registered). On mobile, video is a separate LogicLink stream, so a separate pipe in PC mode is plausible.
Changing one variable at a time: test (b) first with passive reads only (no new writes), then (a).
