# Hardware validation

## Status by area (updated 2026-12-10)

| Area | Status | Evidence |
|---|---|---|
| DJI via Cosmostreamer: live playback | **Hardware validated** | Checks 1, 2, 7 below |
| Hardware decoding (VideoToolbox) | **Hardware validated** | Check 7 |
| Signal interruption recovery (Ethernet, Pi reboot, air unit restart) | **Hardware validated** | Checks 9–11 |
| Sustained playback (15 min fullscreen) | **Hardware validated** on the build before the black-flash fix; about 1 min on the fixed build | Checks 5, 8, run 2 |
| Fullscreen | **Hardware validated**, black flashes fixed (user observation, about 1 min) | Check 8, run 2 |
| Latency | **Measured once**: 133 ms Mac screen → compositor; 0–34 ms behind Pi HDMI | Checks 3, 4 |
| Space shortcut | **Fixed in code, not re-tested on hardware.** Widget test `Space toggles the main source even after clicking a button` | Check 12 |
| Colour (BT.601 vs BT.709) | **Wrong in code** (Flutter applies BT.601 to a BT.709 stream). Correction measured on synthetic bars, off by default; hardware A/B pending | See "Colour" below |
| Analog reception (Kepyur) | **Hardware validated (first run)**: Archer T4U v3, one PAL transmitter on R8, about 3.5 min locked at 50 fps over two runs, no lock losses | "Analog run 1" below |
| HDZero reception (Kepyur) | **Not tested** (no HDZero transmitter). Adapter reaches the 40 MS/s it needs | "Analog run 1" below |
| DJI + analog at the same time | **Not tested** on hardware (each tested alone) | |
| Two-source UI, layouts, Channels/Tune | Synthetic tests only | `apps/spectator/test` |

**Changed 2026-12-10 after the analog run, not yet checked on hardware** (unit and widget tests only):
- Analog: unplugging the T4U should end in "The USB adapter was unplugged" with Start (watchdog: sample blocks stopped 1.5 s and the adapter gone from the bus); a USB 2 port or cable should end in the USB 2 error; Stop should never freeze the UI; a manual tune should show Tuning, then Live.
- DJI: "Playing" now needs a new picture within 250 ms (was 500); a decoder pause shows the last picture dimmed as "Picture frozen". Watch the Repeated/Empty counters and the tile in a 2-minute fullscreen run for false "Picture frozen" flashes. A datagram older than 300 ms in the queue drops the backlog and restarts at the next keyframe ("Dropped late" in diagnostics; expected 0 on the M2).

Builds tested since run 2 (audit fixes, rebuild reduction, frame-notification coalescing) have **not** been run against real video yet. Re-run check 1 and a short fullscreen check on the next bench session.

---

# Analog run 1 (2026-12-10, Archer T4U v3)

**[M]** from the app's status log (one line per second) and the probe tool; **[Q]** user observation. Raw logs: `captures/20261210-t4u/` (gitignored).

**Setup:** TP-Link Archer T4U v3 (`2357:0115`, RTL8822B 2T2R, cut 3) on its USB 3 cradle cable through an Anker USB-C hub. Transmitter: iFlight Force LR FX 1 W, standalone on a LiPo with the camera wired directly, on **R8 (5917 MHz)**, power level unknown (no way to set it without a flight controller), placed a few metres away with the antenna on. Props off; short runs with cool-down.

**Found and fixed: the adapter stayed on USB 2.** The RTL8812BU enumerates at USB 2 after every plug. On USB 2 wifi-sdr streams at most 5 MS/s **[M]**, too slow for analog (20 MS/s) or HDZero (40 MS/s). Kepyur's Android and desktop-web builds request the switch to USB 3 before opening (`web/kepyur_web.cpp` `usb3()`); our bridge did not. `native/sdr/fpv_sdr.cpp` now calls wifi-sdr's `request_usb3` (register writes in RAM only, undone on power loss) when the adapter is on USB 2, waits up to 6 s for it to come back, then opens. Upstream code is unchanged.

| Check | Result |
|---|---|
| Probe, cold plug, before the fix | Opens; firmware 30.20 boots; **USB 2, 5.0 MS/s** [M] |
| Probe with the switch (2 runs from USB 2) | Re-enumerates at SuperSpeed, opens at **USB 3, 40.0 MS/s** [M]. The first of these runs hung after the adapter had switched (no output, killed after 90 s); not reproduced. The switch call is now limited to 5 s on its own thread, and open continues on timeout (that path is untested) |
| App run 1 (adapter already on USB 3) | Scan about 1.5 s, one transmitter, locked on **5916.73 MHz**, **50 fps** (49.6–51.0, PAL), about 2.5 min with no lock loss [M]; "working properly" [Q] |
| App run 2 (cold replug, app does the switch) | Opening about 3 s (switch, reconnect, firmware), scan about 5 s, **about 10 s from Start to locked video**; 61 s locked at 50 fps, no lock loss [M]; video shown [Q] |

**Found and fixed later the same day: the USB 3 switch could deadlock libusb.** The app stayed on "Opening the USB adapter" for ever. Sampled stacks [M]: wifi-sdr's `request_usb3` was in `libusb_exit` → `darwin_exit`, waiting for libusb's macOS hotplug thread; that thread was in `darwin_devices_detached` (the adapter detaching for the switch) waiting for a lock `libusb_exit` held; and every later `libusb_init` (our presence check, devourer's open) blocked on it too. It happens when the switch's context is the last one in the process, so its exit stops the hotplug thread mid-detach (twice in about six switches in today's app sessions). Fix: the bridge keeps one libusb context open for the process's life (`usb_context()` in `native/sdr/fpv_sdr.cpp`), so no exit is ever the last. Check [M]: a scratch harness (not in the repo) ran 20 cycles of USB 2 (wifi-sdr `request_usb2`) → bridge open with the switch → close: **20/20 at USB 3, 2.5–2.6 s each, no hang** (`captures/20261210-t4u/stress1.log`). The harness was not run on the old code; the before rate is from the app sessions.

**Notes:**
- devourer cannot create its lock file in `/tmp` from the sandboxed app ("USB adapter lock unavailable"). It relies on the USB interface claim instead; harmless with one app using the adapter.
- Kepyur's thread priority requests are refused on macOS ("nice -10: refused"), as expected without root. No dropped banks or USB faults were logged in these short runs.
- devourer warns that channel 181 is "outside the characterized range"; that concerns its TX tables, and reception at 5917 MHz worked.
- Not covered yet: HDZero, DJI + analog together, weak signal and fading, diversity/comb settings, long runs, CPU use, latency. The 8822C/E firmware exclusion (docs/firmware-inventory.md) is still to evaluate.
- **Vertical shimmer [Q][M]:** the user saw the picture bounce by one line. Cause: Kepyur line-doubles each field onto the same rows. Measured (temporary edge log, 40 frames): every second field has a black first field line, so frame rows 0–1 flicker; bottom rows never black. `smooth_lines` (CPU about 76 % of a core during that run, no baseline) showed no visible change; a one-row crop fixed the bottom, not the top. Both reverted: known limitation (docs/upstream-contributions.md item 3).
- `rust/src/sdr` tests `no_adapter_reports_error_and_stops_cleanly`, `stop_while_opening_does_not_block` and `rejects_out_of_band_watch` open a real adapter when one is plugged in. Run them with the adapter unplugged.

---

# Phase 2B DJI run (Cosmostreamer → app, then called "FPV Spectator")

**Status: DONE FOR NOW (2026-12-08). User accepted the result; checks 12–13 are partial, and colour comparison was skipped.** Claude guides this interactively, one action at a time. The user does all physical steps.

In the results, **[M]** means measured: numbers from the app's own diagnostics log (`--dart-define=FPV_STATUS_LOG=true`, sampled once per second) or from system tools. **[Q]** means qualitative: the user's visual observation. Raw logs stay local in `captures/20261208-hw2b/` (gitignored).

**Rules:**
- Bench only: **props off**, O4 Air Unit Pro cooling, **aircraft disarmed**.
- **Don't change Cosmostreamer or Mac network settings** (validated 2026-12-08: Pi `192.168.77.1` → Mac `192.168.77.2:3000`, UDP Raw H264, block 1400, RTSP off).
- **ffplay and the app can't both listen on UDP 3000.** Run them one after the other and quit one before starting the other.

## Before starting
- Build: `cd apps/spectator && flutter build macos --release`
- App: `apps/spectator/build/macos/Build/Products/Release/Nobair.app` (was `fpv_spectator.app` at the time of these runs)
- Close anything listening on 3000: `lsof -nP -iUDP:3000` should print nothing.

## Checks

| # | Check | How | Pass criterion | Result |
|---|---|---|---|---|
| 1 | Live Cosmostreamer video | Start app, Start | State "Live", aircraft video visible, diagnostics show `1920 × 1080` (or the actual) and Hardware decode **Yes** | **PASS** (run 1, 2026-12-08). [Q] Real O4 Pro aircraft video displayed in the Flutter app, user: "looks pretty good". [M] Live about 2 s after Start, 1920×1080, hardware decode true. |
| 2 | Offline | Wi-Fi off, repeat 1 | Same as 1 | **PASS** (run 1, 717–807 s). [Q] The user turned Wi-Fi off and reported normal playback. [M] Live for the whole 89 s, 1920×1080, hardware decode, decoded 59.9 fps on average (min 54), about 7.8 Mbit/s, 3 decode errors at start, 0 overflow. Note: when Claude checked afterwards, Wi-Fi was on again (`en0` active), so Wi-Fi off was not independently confirmed by Claude. |
| 3 | Latency vs ffplay | Film a stopwatch (or a fast blinking LED) with the aircraft camera; phone-record the Mac screen and the stopwatch together; repeat with the reference ffplay command | App ≈ ffplay (difference within one frame or so); record ms from the slow-motion video | **PASS, with a caveat** [M]: app stable at 133 ms (screen-capture method, see below). The reference ffplay command drifts from about 833 ms to 3.8 s within 6 s, because it assumes 25 fps on a 60 fps stream. |
| 4 | Latency vs Pi HDMI | Same method with the Pi's HDMI display in the shot | Record difference in ms | **PASS** [M]: the app is 0–34 ms (0–2 display frames, median about 17 ms) behind the Pi HDMI output, from 7 phone photos. [Q]: user saw "almost identical latency". |
| 5 | Sustained stability | 15 min live | No growth in stale frames/s beyond display cadence, queue depth near 0, no overflow, memory flat | **PASS** [M] (fullscreen, 897 s): Live for the whole run, 0 interruptions, 0 decoder resets, 0 queue overflow. Rendered fps steady at 53.3, 52.9 and 53.1 per 5-minute third, so the stale rate does not grow. Memory flat at 138–139 MB. |
| 6 | CPU and memory | Activity Monitor (or `top -pid <pid>`) during 5 | Record % CPU and memory. Expect a low single-digit CPU share with hardware decode | **Measured, above expectation** [M]: `top` every 10 s, 89 samples, fullscreen. CPU **23.4% on average (max 26%) of one core**; memory 138–139 MB, flat. The breakdown (Flutter compositing at Retina fullscreen vs. receive/decode threads) is not yet profiled. |
| 7 | Hardware decoder | Diagnostics "Hardware decode" | "Yes (VideoToolbox GPU buffers)" from frame format | **PASS** [M] run 1: `hardware_decoding=true` for every picture (the frame format is VideoToolbox), avg decode 3.3–4.8 ms. |
| 8 | Fullscreen | `F` / button, 2 min | Smooth, rendered fps unchanged | **PASS (functional)** [M]: 15 min fullscreen at 1920×1080 with hardware decode. Rendered fps averaged 53.1 against 59.8 decoded. [Q] User: "looks really smooth", but with **very brief black flashes** (a fraction of a second). |
| 9 | Ethernet unplug/replug | Unplug the USB-C Ethernet adapter 10 s, replug | "Signal lost" within ~0.5 s, no frozen frame, video resumes by itself | **PASS** (run 2, fixed build). [Q] User: recovery works. [M] Interrupted at 113 s, Live again at 128 s (about 15 s outage including adapter re-enumeration), 1 decoder reset, no app restart. |
| 10 | Pi reboot | Reboot Pi from its UI or power cycle as the user normally does | "Signal lost", then automatic resume | **PASS** (run 1, unplanned). [Q] The Pi stopped showing live video on both the stream and its HDMI output, so the user restarted the Pi. [M] App went Interrupted at about 201 s and resumed automatically at about 343 s with 1 decoder reset and no app restart. |
| 11 | Aircraft video interruption | Power-cycle the air unit (bench, props off) | "Signal lost" or "Receiving, no picture" then resume | **PASS** (run 2). [Q] User restarted the drone; recovery works. [M] Interrupted at 170 s, Live again at 188 s (about 18 s, mostly air unit boot and link), 1 decoder reset. A further 5 s interruption at 193 s preceded the user's Stop at 198 s; its cause is not recorded. |
| 12 | Repeated Start/Stop | 20× Space | Always returns to Live, no error, port released | **PARTIAL** [M]: about 13 Start/Stop cycles by mouse, each Waiting → Receiving (until keyframe) → Live, 0 errors. **Bug [Q]: the Space shortcut did not work** (not yet investigated). |
| 13 | App restart | Quit (⌘Q) and relaunch | Port setting kept, Start works | **PARTIAL**: quit and relaunch OK [M]. Port persistence and Start after relaunch were not confirmed; the user skipped them. |
| 14 | Cleanup | After Stop: `lsof -nP -iUDP:3000` | No socket held; CPU near idle | **PASS** [M]: after ⌘Q, no process remained and UDP 3000 was free. After Stop in run 1: 0.0% CPU. |

**Also capture during check 1** (it informs open questions in ADR-0001):
- B-frames or not, and the datagram pattern. Record the first ~3 s to a private local file while the **app is stopped**: `ffmpeg -f h264 -i udp://0.0.0.0:3000 -t 3 -c copy captures/<date>/cosmo.h264`. Then run `ffprobe -show_frames` on it locally. **Do not commit it.**
- Colour against ffplay (the BT.601 vs BT.709 question).

## Run 1 measurements (2026-12-08, Release build, real Cosmostreamer)

All values are [M] unless marked otherwise. Times are seconds since app launch.

| Item | Value |
|---|---|
| Start → Live | Start pressed at about 68 s, Live at about 70 s |
| Stream | H.264 1920×1080, about 5.4–7.9 Mbit/s (1 s windows), about 120–130 datagrams/s |
| Frame rate, segment A (70–201 s) | Decoded about 50 fps steady, rendered about 50 fps (≈ decoded) |
| Frame rate, segment B (after resume, 343–420 s) | Decoded about 60 fps, rendered 58–60 fps |
| Startup catch-up | The first second decoded 92 pictures (a burst from the sender). 91 were dropped as stale, so no latency built up. Stale drops in steady state: about 0.1 per second. |
| Avg decode time | 3.3 ms at start, settling at 4.7 ms (cumulative average) |
| Decode errors | 15 in the first second, +22 at about 154 s (frame rate dipped to 28 fps for 1 s, then recovered). FFmpeg concealed them; playback continued. |
| Queue overflow | 0 |
| Interruption | No data from about 201 s to 343 s (about 142 s). State went to Interrupted (Signal lost), then **recovered automatically** at about 343 s with 1 decoder reset and no restart. Cause [Q]: Cosmostreamer stopped producing live video (no video on its HDMI output either), and the user restarted the Pi. This was a source-side problem, not caused by the app. |
| Process at end (idle after Stop) | RSS 146 MB, 0.0% CPU |

**Offline segment (717–807 s) [M]:** decoded 59.9 fps on average and rendered 54.9 fps on average. 479 stale pictures were dropped in 89 s, about 5 per second, which is more than the synthetic test (about 1–2 per second). The display is likely 60 Hz and the stream about 60 fps without vsync alignment, so some drops are expected. Re-check during the sustained and fullscreen runs (checks 5 and 8) before drawing conclusions.

**Open questions from run 1:**
- Why about 50 fps before the Pi restart and about 60 fps after? The app doesn't change the stream, so the sender's frame rate changed (the Pi/goggles USB session may have restarted in a different mode). Watch for this in later runs; nothing to change in the app.
- The Pi lost its live feed on its own once (on both HDMI and stream). That is outside the app; note it if it happens again.

## Latency measurement method (used for checks 3 and 4)

[M] A screen-capture method with no slow-motion video:
- A local web page shows a millisecond timer (`performance.now`, redrawn every display frame) on the left half of the Mac screen. The player under test is on the right half.
- The aircraft camera films the timer on the Mac screen.
- `screencapture` grabs both halves in one composited frame. The latency is the timer value minus the timer value visible inside the video.
- **What this covers:** Mac display panel (timer) → O4 Pro camera and encoder → radio → Goggles 2 → USB → Pi/Cosmostreamer → Ethernet → player receive and decode → macOS compositor.
- **What it excludes:** the final panel scan-out of the video. That stage is identical for both players.
- **Resolution:** the timer advances only once per display refresh (about 16.7 ms at 60 Hz), so single readings are quantised to that. Blurred digits, where the camera exposure straddled two timer values, are read as the earlier value.

### Check 3a: FPV Spectator (Release, run 1, 2026-12-08 19:50 WIB)

| Shot | Real timer (s) | Timer in video (s) | Latency (ms) |
|---|---|---|---|
| 1 | 22.010 | 21.84x (blurred) | about 165 (blur, least reliable) |
| 2 | 23.110 | 22.977 (blurred) | about 133 |
| 3 | 24.209 | 24.076 | 133 |
| 4 | 25.342 | 25.210 | 132 |
| 5 | 26.443 | 26.310 | 133 |
| 6 | 27.576 | 27.443 | 133 |
| 7 | 28.676 | 28.543 | 133 |
| 8 | 29.776 | 29.64x (blurred) | about 130–135 |
| 9 | 30.910 | 30.775 | 135 |
| 10 | 32.009 | 31.87x (blurred) | about 130–135 |

**Result [M]:** median **133 ms** end to end from the Mac screen to the macOS compositor. 7 of the 8 clearly readable shots are 132–135 ms, so this is stable. That is about 8 display frames at 60 Hz. The 10 raw screenshots are kept locally in `captures/20261208-hw2b/lat-app/` and are not committed.

### Check 3b: reference ffplay command (same setup, 2026-12-08 19:52 WIB)

The exact reference command was used, plus window placement only (`-left/-top/-x/-y/-window_title`).

**Finding [M]: with the current stream, the reference ffplay command does not stay live. Its latency grows without bound.**
- The ffplay log says `Stream #0: not enough frames to estimate rate` and `Video: h264, 25 fps`. With `-probesize 32 -analyzeduration 0` it assumes 25 fps.
- The stream actually arrives at about 60 fps (app diagnostics: 59–60 fps decoded since the Pi restart).
- So ffplay presents at 25 fps while frames arrive at about 60 fps. Its video queue (`vq`) grew from 0 to 21.6 MB in 47 s, and `-framedrop` never triggers.
- Run 3b-1, 47 s after start: ffplay still showed scenes several seconds old. The timer wasn't visible yet, so no number could be read.
- Run 3b-2, measured right after start (8 shots, 0.7 s apart, from about 1.2 s after launch):

| Shot | Real timer (s) | Timer in ffplay video (s) | Latency (ms) |
|---|---|---|---|
| 1 | 42.208 | 41.375 | 833 |
| 2 | 42.941 | 41.674 | 1267 |
| 3 | 43.675 | 41.975 | 1700 |
| 4 | 44.407 | 42.275 | 2132 |
| 5 | 45.108 | 42.575 | 2533 |
| 6 | 45.841 | 42.875 | 2966 |
| 7 | 46.575 | 43.175 | 3400 |
| 8 | 47.274 | 43.475 | 3799 |

The ffplay video timeline advances 0.300 s per 0.73 s of real time, a 0.41× rate. That is 25/60 = 0.42, consistent with 25 fps presentation of a 60 fps stream.

**Conclusion for check 3: PASS with a caveat [M].**
- FPV Spectator holds a stable **133 ms** latency.
- The reference ffplay command starts at about **0.8 s** or more and drifts by about +0.6 s per second.
- The earlier qualitative "ffplay ≈ Pi HDMI" observation probably held only for a short view, or for a stream rate closer to 25 fps. That was not verified.
- A fair "best-case ffplay" baseline would need a changed command (for example forcing the input frame rate). That is not done, because it would no longer be the reference.
- The Pi HDMI comparison (check 4) is the better baseline.

### Check 4: FPV Spectator vs Pi/Cosmostreamer HDMI (2026-12-08 19:56 WIB)

**Method [M]:**
- The HDMI monitor sat above the Mac. The aircraft camera filmed the Safari timer on the Mac.
- The user took 7 phone photos, each showing three things: the real timer (Mac), the timer in the Pi HDMI output, and the timer in FPV Spectator.
- The photos include each display's own panel latency. The external monitor's input lag is unknown and is included in the HDMI number.
- The phone camera often captured two timer values blended. Where a value is ambiguous, the table shows a range.
- The photos stay in the user's Photos library and were not copied into the repo.

| Photo | Real timer (s) | HDMI shows (s) | App shows (s) | HDMI latency (ms) | App latency (ms) | App − HDMI (ms) |
|---|---|---|---|---|---|---|
| 1 | 89.007 | 88.874 | 88.840 | 133 | 167 | +34 |
| 2 | 90.574 / 90.607 | 90.474 | 90.440 | 100–133 | 134–167 | +34 |
| 3 | 91.907 | 91.774 | 91.774 | 133 | 133 | 0 |
| 4 | 93.474 / 93.507 | 93.373 / 93.40x | 93.340 / 93.373 | about 100–133 | about 100–167 | 0 to +33 |
| 5 | 94.007 / 94.040 | 93.906 | 93.906 | 100–134 | 100–134 | 0 |
| 6 | 94.773 | 94.673 / 94.64x | 94.640 / 94.673 | 100–133 | 100–133 | 0 to +33 |
| 7 | 95.97x / 96.007 | 95.873 / 95.903 | 95.840 / 95.873 | about 100–134 | about 134–167 | about +30 |

**Result [M]:** FPV Spectator shows the same frame as the Pi HDMI output, or is up to **2 display frames (0–34 ms) behind**. The typical difference is about 0–1 frame (median about 17 ms).
- Both paths are about 100–167 ms glass to glass in these photos.
- This matches the screenshot measurement of 133 ms and the user's qualitative "almost identical latency" [Q].
- **Check 4: PASS** for "comparable to Pi HDMI". The residual 0–2 frames fit the parser's one-frame look-ahead (ADR-0001) plus the extra Ethernet/compositor hop. They are not proven to come from either.

### Checks 5, 6 and 8: sustained fullscreen run (2026-12-08 20:03–20:18 WIB)

[M] From the app's status log (897 samples) and `top -pid` (89 samples, 10 s apart):

| Metric | Value |
|---|---|
| State | Playing 897/897 s (Idle only before Start and after Stop) |
| Decoded fps | average 59.8, minimum 41 (1 s windows) |
| Rendered fps (frames handed to the Flutter texture) | average 53.1, minimum 32. 150 of 897 s were below 45 fps. |
| Stale frames dropped | 6060 of 53630 decoded (11.3%, about 6.7 per second), steady over time |
| Decode | hardware throughout, 4.9 ms average, 105 decode errors (concealed), 0 decoder resets |
| Network | about 7.6 Mbit/s average, 651,660 datagrams, 0 queue overflow |
| CPU (top, % of one core) | average 23.4%, max 26.0% |
| Memory (top) | 138–139 MB steady (155 MB at the first sample) |

**Interpretation, not yet verified:**
- About 11% of decoded frames never reach the display. The newest-frame policy is working as designed, so latency doesn't build up.
- The drop rate is higher than with the synthetic stream (about 3%). Likely contributors are arrival jitter of the real stream (frames delivered in bursts) against the 60 Hz display, and the parser releasing access units in bursts.
- CPU use is about 23% of one core, higher than expected. Profile before changing anything.
- No architecture change was made in this phase.

### Finding: brief black flashes during playback

- **[Q] Observed:** during the fullscreen run, very short black flashes appeared in otherwise smooth video. The user rated the result as "really good" for group viewing.
- **Likely cause (verified in Flutter engine source, 3.41.2, `shell/platform/embedder/embedder_external_texture_metal.mm`; not yet confirmed on hardware by a fix):**
  - `MarkNewFrameAvailable()` sets `last_image_ = nullptr`. The next paint then calls our `copyPixelBuffer`.
  - Our decode thread calls `textureFrameAvailable` once per decoded picture. When two pictures arrive within one display frame, the first raster pass takes the newest picture, and a later pass can find the mailbox empty.
  - In that case `copyPixelBuffer` returns nil, `ResolveTexture` returns null, and **nothing is painted for that frame**, so the frame shows black.
  - This lines up with the burst arrivals behind the 11% stale drops.
- **Candidate fix** (presenter only, no pipeline change): keep the last presented buffer and hand it out again when no newer one is pending. Release it on signal loss and on stop, so a frozen frame is still never shown as live.

### Run 2: fixed build (presenter re-issues the last picture), 2026-12-08 about 20:25 WIB

- **Fix:** `Presenter::take_for_display` returns the newest picture, or the last one shown when nothing newer is pending. `clear()` (on signal loss or stop) releases both. Rust tests: 30 pass, including `display_reissues_last_picture_until_cleared`.
- **[Q] Black flashes:** gone. User watched about 1 minute fullscreen and reported "black flashes gone".
- **[M] Run 2 frame rates:** about 58.9 fps decoded and 50.7 fps of new frames rendered on average over 83 live seconds. Re-shown frames are not counted as rendered.
- The 15-minute sustained run was **not repeated** on the fixed build. The user judged it unnecessary, because the change only affects which buffer is handed to the display.

**Not done:** colour comparison against the goggles/HDMI (BT.601 vs BT.709). The user reported no colour problem and accepted the result. Revisit only if a difference is noticed.

**Known issues at the end of run 2** (status 2026-12-08):
- The Space shortcut doesn't toggle the receiver. **Fixed in code later the same day**, with a widget test; not re-tested on hardware.
- About 11% of decoded pictures are replaced before display ("stale") with real stream bursts. This is the newest-picture policy working, not visible stutter by itself. See "What the frame-rate numbers mean" below.
- CPU about 23% of one core in fullscreen (not profiled).

---

# Measurement terms and method (for future runs)

Different numbers measure different things. Don't compare them as if they were the same.

| Term | What it covers | How we get it |
|---|---|---|
| Screen-to-compositor latency | Mac screen (timer) → drone camera → radio → goggles → Pi → Ethernet → receive, decode → macOS compositor. Excludes the final panel scan-out. | Timer method of check 3. The 133 ms result is this. |
| Glass-to-glass (camera-to-display) latency | The same, plus the display panel. | Phone photo of both screens (check 4). Includes each panel's input lag. |
| Delay relative to another display | Difference between two players filmed in the same photo. | Check 4: 0–34 ms behind Pi HDMI. Not an absolute latency. |
| Decode time | Time inside the decoder per picture. | App diagnostics ("avg decode"). A few ms; not end-to-end latency. |
| Decoded fps | Pictures out of the decoder per second. | App diagnostics. |
| Rendered fps (DJI) | **New** pictures the Flutter texture took per second. Re-shown pictures are not counted. | App diagnostics. |
| Presented fps | Frames the display actually showed. | **Not measured.** Needs a high-speed camera or display tracing. |
| CPU | Average and peak, in % of **one** core. | `top -pid <pid> -l 0 -s 10`. |
| Memory | Resident memory (RSS / `top` MEM). Not the same as Activity Monitor's "Memory" column. | `top`. |

## Fair comparison with ffplay

The reference ffplay command from the original setup is kept above as historical evidence. On this 60 fps stream it presents at 25 fps (raw H.264 has no timestamps, and with `-probesize 32` ffplay guesses 25 fps), so its latency grows without limit. That makes it a poor latency baseline.

For a fair best-case ffplay baseline, on the same bench, one player at a time on UDP 3000 (never both):

1. Same source and settings: Cosmostreamer unchanged, same Ethernet link, same Mac, same window size, the player on the same display.
2. Run two ffplay variants, each for at least 10 timer shots starting at least 10 s after launch (so start-up catch-up doesn't count):
   - **A, frame rate forced:** `ffplay -f h264 -framerate 60 -fflags nobuffer -flags low_delay -framedrop -probesize 32 -analyzeduration 0 udp://0.0.0.0:3000`
   - **B, display immediately:** `ffplay -f h264 -fflags nobuffer -flags low_delay -framedrop -probesize 32 -analyzeduration 0 -vf setpts=0 udp://0.0.0.0:3000`

   Watch ffplay's own status line: the queue size (`vq`) must stay near 0, otherwise the run isn't live.
3. Then run Nobair the same way. Use the same timer page and the same screenshot method, and read the values in the same way (blurred digits count as the earlier value).
4. Repeat the whole set twice and report the median and the range for each player. Say how many shots were unreadable.

Only claim that Nobair is faster or slower than ffplay if the medians differ by more than one display frame (about 17 ms) in both repetitions.

## What the frame-rate numbers mean

Earlier DJI runs showed about 59.8 decoded fps against 53.1 rendered fps (check 5). Here is how each number is computed (code review 2026-12-08):

- **Decoded fps:** pictures out of the decoder (`session/mod.rs`, counted before `Presenter::publish`).
- **Rendered fps:** pictures the Flutter texture **took new** (`Presenter::take` via `copyPixelBuffer`). Flutter asks for at most one picture per display frame, and only after a frame-available notification. Re-shown pictures are not counted.
- **Stale drops** (decoded minus rendered): a newer picture replaced an older one before any display frame took it. Those pictures were decoded but never shown. At 60 fps on a 60 Hz display, that shows up as a small judder (one picture skipped, the next held), **not** as black and not as added latency.
- **Possible causes it cannot tell apart:**
  - bursty arrival from the network or the parser;
  - a display frame that started late because the main thread was busy (on macOS, Flutter runs Dart on the main thread, and frame notifications queue behind it);
  - a 59.94 vs 60 Hz mismatch, which explains only about 0.06 fps.
- **What it does not count:** pictures the compositor dropped later, repeated display frames, and black frames.

**Added 2026-12-08:** the DJI status now also reports:
- `reshown_frames`: display frames that repeated the previous picture;
- `empty_display_frames`: display frames that got **no** picture, which would paint black.

While playing, `empty_display_frames` should stay flat. These are new counters and have not been run on hardware yet. Builds after 2026-12-08 also cut UI rebuilds and merge frame notifications (commit `402bad7`). Re-measure rendered fps on the next bench session before drawing conclusions. **Don't add buffering to raise rendered fps.** Low latency comes first.

## Colour: BT.709 stream shown with BT.601 colours (found 2026-12-08; correction prepared, off by default)

**Measured:**
- The real DJI stream is BT.709, limited range (ffplay log in `captures/20261208-hw2b/`, local only).
- VideoToolbox tags its NV12 (`420v`) output correctly: `YCbCrMatrix = ITU_R_709_2`.

**Engine source (Flutter 3.41.2, `FlutterExternalTexture.mm`):** Flutter ignores those tags on NV12 buffers. It picks BT.601 from the pixel format alone. Range (video vs full) is handled correctly; the matrix is always BT.601.

**Test fixture:** `rust/tests/fixtures/smptehdbars_640x360_bt709.h264`, synthetic SMPTE bars tagged BT.709. FFmpeg's own converter (swscale) gives these reference values for its top-row bars:

| Bar | BT.709 (correct) | BT.601 (what Flutter does) |
|---|---|---|
| Red | 173, 0, 1 | 158, 0, 3 |
| Green | 14, 223, 5 | 31, 255, 12 |
| Blue | 0, 0, 181 | 1, 0, 174 |

Greys are the same either way.

**What was tried (2026-12-08):**

1. **VideoToolbox outputs BGRA directly** (`hw_frames_ctx.sw_format = BGRA`, plus full range so FFmpeg accepts it). **Rejected.**
   - It decodes on the hardware, but every bar matched the **BT.601** column within ±1, for example red 158,0,3. So it does not fix the colour.
   - An earlier review had reported this approach as correct. That report was wrong. This is why nothing is enabled without a measured test.
2. **NV12 → BGRA with `VTPixelTransferSession`**, a GPU conversion that reads the BT.709 tags. **Correct, prepared, off by default.**
   - Every bar matched the **BT.709** column within ±1. Test: `rust/tests/colour.rs`.
   - Cost, measured on this M2 with a synthetic 1080p60 BT.709 stream (299 frames): about **1.5–2 ms more per frame** on the decode thread (4.5 ms vs 2.5–3.0 ms). That adds the same amount of latency per picture.
   - Each picture grows from 3.1 MB to 8.3 MB. Flutter no longer runs its own YUV→RGB pass for it.
   - The pipeline stays hardware-backed: IOSurface buffers and no CPU copy.
   - If a conversion fails, that picture falls back to NV12.

**How to switch it on, for the A/B only:**
- Start the app from Terminal with `NOBAIR_DJI_COLOUR=bgra apps/spectator/build/macos/Build/Products/Release/Nobair.app/Contents/MacOS/Nobair`. Anything else keeps the validated NV12 path.
- The diagnostics panel's "Colour" row shows which path is active:
  - `420v · BT.601 (Flutter)`;
  - `BGRA · stream matrix (test)`.

  The status log prints it as `px=`.
- Not yet run inside the app with live video.

**Hardware A/B procedure** (one step at a time, same bench, never two programs on UDP 3000):
1. Point the drone camera at something colourful and saturated (a red, green and blue object, or colour bars on a phone screen), with the Pi HDMI monitor in view as the reference.
2. **A:** normal launch. Fullscreen 30 s. Photograph the Mac and the HDMI monitor together, three photos. Note the diagnostics Colour row, CPU (`top`) and rendered fps.
3. Quit. **B:** launch with `NOBAIR_DJI_COLOUR=bgra`. Same scene, same three photos, same notes. Check the Colour row says `BGRA`.
4. Latency for both: the timer method of check 3, at least 10 shots each.
5. **Decision rule:** adopt B only if:
   - its colours match the HDMI reference better ([Q] plus photos);
   - the latency median is no more than one display frame (17 ms) worse;
   - CPU and rendered fps don't get noticeably worse;
   - there are no new flashes.

   Otherwise keep A and record why.

## Remaining black-flash hypotheses (if flashes come back)

Status: the flashes were gone in run 2 (user observation, about 1 minute). If they return, these are the remaining candidates, from code and engine review:

1. **Brief "Receiving" state.** If datagrams arrive but no picture decodes for more than 250 ms (500 ms before 2026-12-10), the DJI tile leaves the playing state. Since 2026-12-10 it keeps the last picture dimmed ("Picture frozen") instead of removing the video. The sustained log never showed this, so it's unlikely.
2. **The window's fullscreen animation**, when toggling only.
3. **The texture cache failing to wrap a buffer.** Rare, never observed.

Procedure (one step at a time, bench rules as above):
1. Run the current build with `--dart-define=FPV_STATUS_LOG=true`. Go live, fullscreen, for 2 minutes, and say "now" at each flash.
2. Compare each "now" with the log:
   - a state other than `playing` points to cause 1;
   - a rising `empty_display_frames` points to 3;
   - neither points to the compositor.
3. Press `F` five times, then `1`, `2`, `3` five times each, and report flashes only at those moments (cause 2).
