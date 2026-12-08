# Phase 2B hardware validation plan (Cosmostreamer → FPV Spectator)

**Status: NOT YET PERFORMED.** Every result below is pending. Claude guides this interactively, one action at a time. The user does all physical steps.

**Rules:**
- Bench only: **props off**, O4 Air Unit Pro cooling, **aircraft disarmed**.
- **Don't change Cosmostreamer or Mac network settings** (validated 2026-12-08: Pi `192.168.77.1` → Mac `192.168.77.2:3000`, UDP Raw H264, block 1400, RTSP off).
- **ffplay and the app can't both listen on UDP 3000.** Run them one after the other and quit one before starting the other.

## Before starting
- Build: `cd apps/spectator && flutter build macos --release`
- App: `apps/spectator/build/macos/Build/Products/Release/fpv_spectator.app`
- Close anything listening on 3000: `lsof -nP -iUDP:3000` should print nothing.

## Checks

| # | Check | How | Pass criterion | Result |
|---|---|---|---|---|
| 1 | Live Cosmostreamer video | Start app, Start | State "Live", aircraft video visible, diagnostics show `1920 × 1080` (or the actual) and Hardware decode **Yes** | pending |
| 2 | Offline | Wi-Fi off, repeat 1 | Same as 1 | pending |
| 3 | Latency vs ffplay | Film a stopwatch (or a fast blinking LED) with the aircraft camera; phone-record the Mac screen and the stopwatch together; repeat with the reference ffplay command | App ≈ ffplay (difference within one frame or so); record ms from the slow-motion video | pending |
| 4 | Latency vs Pi HDMI | Same method with the Pi's HDMI display in the shot | Record difference in ms | pending |
| 5 | Sustained stability | 15 min live | No growth in stale frames/s beyond display cadence, queue depth near 0, no overflow, memory flat | pending |
| 6 | CPU and memory | Activity Monitor (or `top -pid <pid>`) during 5 | Record % CPU and memory. Expect a low single-digit CPU share with hardware decode | pending |
| 7 | Hardware decoder | Diagnostics "Hardware decode" | "Yes (VideoToolbox GPU buffers)" from frame format | pending |
| 8 | Fullscreen | `F` / button, 2 min | Smooth, rendered fps unchanged | pending |
| 9 | Ethernet unplug/replug | Unplug the USB-C Ethernet adapter 10 s, replug | "Signal lost" within ~0.5 s, no frozen frame, video resumes by itself | pending |
| 10 | Pi reboot | Reboot Pi from its UI or power cycle as the user normally does | "Signal lost", then automatic resume | pending |
| 11 | Aircraft video interruption | Power-cycle the air unit (bench, props off) | "Signal lost" or "Receiving, no picture" then resume | pending |
| 12 | Repeated Start/Stop | 20× Space | Always returns to Live, no error, port released | pending |
| 13 | App restart | Quit (⌘Q) and relaunch | Port setting kept, Start works | pending |
| 14 | Cleanup | After Stop: `lsof -nP -iUDP:3000` | No socket held; CPU near idle | pending |

**Also capture during check 1** (it informs open questions in ADR-0001):
- B-frames or not, and the datagram pattern. Record the first ~3 s to a private local file while the **app is stopped**: `ffmpeg -f h264 -i udp://0.0.0.0:3000 -t 3 -c copy captures/<date>/cosmo.h264`. Then run `ffprobe -show_frames` on it locally. **Do not commit it.**
- Colour against ffplay (the BT.601 vs BT.709 question).
