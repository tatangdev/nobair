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

Private captures from real hardware stay out of git (`captures/`, `*.h264`
elsewhere is ignored).
