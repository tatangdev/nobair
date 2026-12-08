# ADR-0001: Live media pipeline for the raw UDP H.264 receiver

- Status: **Accepted** (Phase 2A, 2026-12-08). Decided on synthetic and localhost evidence; later **validated with real Cosmostreamer video** on 2026-12-08 ([hardware-validation.md](hardware-validation.md)).
- Scope: macOS on Apple Silicon now; a credible path to Windows.

## Context

The reference that already works on the hardware is:

```bash
ffplay -f h264 -fflags nobuffer -flags low_delay -framedrop \
  -probesize 32 -analyzeduration 0 udp://0.0.0.0:3000
```

The input is Cosmostreamer "UDP Raw H264": an Annex-B byte stream cut into 1400-byte datagrams, with no RTP and no container. That means:
- there are no sequence numbers, so loss cannot be measured exactly;
- there are no timestamps;
- the stream has been observed as 1920×1080 at a reported 60 fps, but the app must not assume that.

The priorities are minimal added latency, smooth playback, low resource use and portability. Per-frame pixels must not travel through Dart.

## Candidates evaluated

### A. libmpv via media_kit
Evaluated by source review only: the media-kit repo, pub.dev and libmpv-darwin-build, read 2026-12-08. Nothing was installed. Findings:
- **The stock macOS build probably can't open this stream.** media_kit_libs_macos_video uses libmpv-darwin-build "default" (FFmpeg 6.0, mpv 0.36). It configures `--disable-all` and then enables an allow-list.
  - That list has **no raw `h264` demuxer** and no explicit `udp` protocol. `udp` likely comes in through `rtp`.
  - So `udp://` with `demuxer-lavf-format=h264` is expected to fail without a custom libmpv build.
- **The latest pub release is old.** `media_kit_libs_macos_video` 1.1.4 is from 2023-09. `media_kit` itself is 1.2.6 from 2025-12. The repo is still active, but releases are slow.
- **Rendering adds a GPU pass.** On macOS it renders through the libmpv OpenGL render API into a BGRA IOSurface-backed CVPixelBuffer. That is zero-copy into Flutter, but it adds a GL render pass and mpv's own frame timing on top of decode. Windows uses ANGLE and a DXGI shared handle.
- **Low-latency tuning is possible but fights the defaults.** mpv options can be set through `NativePlayer.setProperty`, but media_kit's defaults (`cache: yes`, `cache-on-disk: yes`) must be overridden.
- **Diagnostics are not typed.** `hwdec-current`, frame-drop counts and fps are only reachable as raw mpv properties. Network-level counters (datagrams, time since last datagram) aren't available because mpv owns the socket.
- **Verdict:** not the simplest path for *this* stream. A custom libmpv/FFmpeg build would be required anyway, which removes the main advantage.

### B. FFmpeg libavcodec (parser + decoder + VideoToolbox hwaccel), Rust-owned UDP. **Selected.**
**Prototype.** A C shim (`rust/native/fpv_decoder.c`) plus a localhost harness, using Homebrew FFmpeg 9.1 (libavcodec 63.24.100) on a MacBook Air M2 running macOS 27.2.1. Test stream: synthetic 1080p60 x264 (`testsrc2`, about 20 Mbit/s, no B-frames), sent as 1400-byte datagrams.

**Harness results:**
- 300 frames sent, 299 decoded. All were VideoToolbox output: IOSurface-backed `420v` NV12 `CVPixelBuffer`s.
- Average send/receive time was **2.3 ms per frame**, with zero decode errors.
- The one missing frame is the parser's look-ahead (see "Framing" below).

**Integrated app results** (Flutter macOS debug build, same synthetic stream to `127.0.0.1:3000`, about 20 Mbit/s):
- Steady state was about 60 fps decoded and **54–59 fps handed to the Flutter texture**. The rest were dropped as stale by design.
- Average decode time 2.0 ms, 0 decode errors, 0 queue overflow.
- Hardware decoding was confirmed by the frame format, not by configuration.
- Signal loss was detected within about 0.5 s. Playback recovered automatically, with one decoder reset.
- A screenshot confirmed the picture renders in the Flutter window at the correct aspect ratio.
- **Release build** (AOT, same stream, 5 s): 59–60 rendered fps in steady state, 2.3 ms average decode, 0 errors. `ps` showed about 1.6% CPU averaged over the process lifetime and 124 MB RSS. That is a rough figure, not a profile.
- **Session start cost:** the first picture after start took about 13 ms to decode (VideoToolbox session creation). Steady state is about 2 ms.

**Verdict:** this reproduces ffplay's processing (the same FFmpeg parser and decoder) while removing ffplay's demuxer and probe stages. It gives exact network diagnostics and hands GPU buffers to Flutter without copies.

### C. Custom Annex-B parser + direct VideoToolbox (`VTDecompressionSession`)
Not built. It would mean owning access-unit assembly, SPS/PPS and format changes, multi-slice pictures, loss and corruption handling, recovery points and decoder re-initialisation. FFmpeg already does all of that correctly, and B gives the same hardware decoder and the same output buffers. It also does nothing for Windows. **Rejected for now.** Revisit only if a measured problem in B (for example the parser look-ahead) can't be solved inside B.

## Decision

```text
UDP socket (Rust, std)            net thread: recv_from, source filter, counters
   │ bounded queue (2048 datagrams, ~2.9 MB at 1400 B)
   ▼
FFmpeg av_parser_parse2 (H.264)    decode thread: access-unit assembly
FFmpeg avcodec + VideoToolbox      hwaccel; AV_CODEC_FLAG_LOW_DELAY; slice threads only
   │ +1 retained IOSurface-backed CVPixelBuffer (NV12), never copied
   ▼
Presenter: single-slot latest-frame mailbox (stale frames dropped, counted)
   │ frame-available callback → FlutterTextureRegistry.textureFrameAvailable
   ▼
Flutter raster thread: copyPixelBuffer → fpv_texture_take_latest → CVMetalTextureCache
```

**Rust owns:**
- the socket, the threads and the session lifecycle;
- state derivation and diagnostics;
- the latest-frame mailbox.

**FFmpeg owns** everything H.264: parsing, reference state, concealment and hardware decode.

**The platform layer** (Swift, about 80 lines) owns only the Flutter texture registration.

**Dart** sees commands, settings and a 4 Hz status snapshot.

## How the pipeline handles the stream

| Concern | Handling |
|---|---|
| Stream framing | Datagram payloads are concatenated in arrival order and fed to `av_parser_parse2`, which finds start codes across datagram boundaries and assembles access units, including multi-slice pictures. |
| Parser look-ahead | The parser emits access unit N only once N+1 begins, so up to one frame interval (about 16.7 ms at 60 fps) of potential delay. **ffplay has the same behaviour** (its raw h264 demuxer uses the same parser), so this is parity, not a regression. A possible future reduction: flush the parser when a datagram is short (< block size), if hardware captures show that frame ends always coincide with short datagrams. Do that only with that evidence. |
| Packet loss / corruption | Not detectable exactly: there are no sequence numbers. FFmpeg's H.264 decoder conceals errors and flags such frames as `corrupt` (counted). The reference state recovers at the next IDR or recovery point. Malformed input produces no pictures, and the state stays "Receiving", never "Playing". |
| Queue overflow | If the decode thread falls behind, datagrams beyond the bounded queue are dropped and counted (`queue_overflow_datagrams`). This is equivalent to network loss. Memory stays bounded. |
| Compressed interframes | Never dropped deliberately; every received datagram reaches the decoder. |
| Timestamps | None generated or needed. Pictures are presented as soon as they are decoded (ffplay's `-framedrop`/nobuffer behaviour). There is no A/V sync, clock or jitter buffer. |
| Presentation order | `AV_CODEC_FLAG_LOW_DELAY`; output in decode order. The observed DJI stream must be checked for B-frames: with B-frames FFmpeg would add reorder delay. Verify with the diagnostics (decoded fps vs. access units) and `ffprobe` during hardware validation. |
| Stale frames | A single-slot mailbox: a newer picture replaces an unconsumed one (`dropped_stale_frames`). Queue depth to the display is 0 or 1. |
| Signal loss | No datagram for 500 ms means **Interrupted**. The pending picture is released, and the UI hides the texture and shows "Signal lost". A frozen frame is never shown as live. |
| Recovery | When data resumes after more than 500 ms, the parser and decoder are reset (`avcodec_flush_buffers` plus a new parser). Decoding restarts at the next decodable random-access point. No app restart is needed. |
| Resolution / parameter change | Handled by FFmpeg and the VideoToolbox hwaccel, which re-creates its session on SPS change. Width and height are reported per picture. Covered by a 320×240 → 640×360 test. |
| Hardware decode evidence | `hardware_decoding = true` only when the delivered picture's format is `AV_PIX_FMT_VIDEOTOOLBOX`. If VideoToolbox fails, FFmpeg falls back to software, the picture is CPU-copied into an IOSurface NV12 buffer, and diagnostics show "No (software decode)". |
| Threads | Neither the UI isolate nor the Flutter raster thread does decode work. The raster thread only takes a retained pointer. |

## Known limitations and open questions

- **Colour matrix.** Flutter's macOS external texture converts NV12 with **BT.601** coefficients (`FlutterExternalTexture.mm`, Flutter 3.41.2). HD H.264 is normally BT.709, which means a slight hue shift versus ffplay. The fix, if it's visible on real footage: ask VideoToolbox for BGRA through `hw_frames_ctx.sw_format` (a GPU conversion inside the decoder, about 0.5 GB/s of extra bandwidth at 1080p60). Decide after a side-by-side comparison with ffplay on real video. **Update 2026-12-08:** the real stream is confirmed BT.709. A prototype showed that `sw_format = BGRA` alone falls back to software decoding; it also needs `color_range` set to full in `get_format`. See [hardware-validation.md](hardware-validation.md#colour-bt709-stream-shown-with-bt601-colours-found-2026-12-08-not-fixed). Not adopted until a hardware A/B.
- **Display cadence.** About 57–59 of 60 fps were rendered locally. 60 Hz content against a 60 Hz display without vsync alignment drops an occasional frame. That's expected, and the newest frame always wins.
- **Latency** was measured on hardware (2026-12-08): 133 ms screen-to-compositor, 0–34 ms behind the Pi's HDMI output. The in-app timings are still decode time and data age only.
- **Homebrew FFmpeg is GPL-3.0 and development-only.** See [packaging.md](packaging.md).
- **H.265 is not supported** (not required by the verified stream). It would be a codec-ID parameter in the shim.

## Windows path (Phase 3, not implemented)

- **Decoder.** The same shim and Rust core, built against an LGPL FFmpeg with the `d3d11va` hwaccel. That produces `ID3D11Texture2D` NV12 frames.
- **Texture.** Flutter Windows accepts only RGBA/BGRA GPU surfaces (`FlutterDesktopGpuSurfaceDescriptor`, DXGI shared handle or `ID3D11Texture2D`). So one GPU conversion pass (`ID3D11VideoProcessor` NV12→BGRA into a shared texture) is required.
- **Fallback.** A software decode fallback to a pixel-buffer texture.
- **Build.** `build.rs` currently refuses non-macOS targets on purpose.
