# Synthetic H.264 fixtures

Generated locally from FFmpeg's built-in `testsrc2` pattern (no camera or
aircraft footage). Raw Annex-B, baseline profile, no B-frames, IDR every 30
frames. Regenerate with:

```bash
ffmpeg -f lavfi -i testsrc2=size=320x240:rate=30 -t 2 -c:v libx264 -preset veryfast \
  -tune zerolatency -profile:v baseline -bf 0 -g 30 -b:v 300k -pix_fmt yuv420p \
  -f h264 testsrc_320x240_30fps.h264      # 60 frames
ffmpeg -f lavfi -i testsrc2=size=640x360:rate=30 -t 1 -c:v libx264 -preset veryfast \
  -tune zerolatency -profile:v baseline -bf 0 -g 30 -b:v 500k -pix_fmt yuv420p \
  -f h264 testsrc_640x360_30fps.h264      # 30 frames
```

Colour test (`tests/colour.rs`): SMPTE HD bars tagged BT.709, limited range,
15 frames:

```bash
ffmpeg -f lavfi -i smptehdbars=size=640x360:rate=30 -t 0.5 -c:v libx264 -preset veryfast \
  -tune zerolatency -profile:v baseline -bf 0 -g 15 -b:v 400k -pix_fmt yuv420p \
  -color_primaries bt709 -color_trc bt709 -colorspace bt709 -color_range tv \
  -bsf:v h264_metadata=video_full_range_flag=0:colour_primaries=1:transfer_characteristics=1:matrix_coefficients=1 \
  -f h264 smptehdbars_640x360_bt709.h264
```

Private captures from real hardware stay out of git (`captures/`, `*.h264`
elsewhere is ignored).
