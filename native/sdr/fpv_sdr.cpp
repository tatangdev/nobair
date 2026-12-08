// SPDX-License-Identifier: GPL-2.0-or-later
// See fpv_sdr.h. Wraps kp::Radio from Kepyur (GPL-2.0, github.com/gilankpam/kepyur,
// pinned as third_party/kepyur).
#include "fpv_sdr.h"

#include <cstdlib>
#include <cstring>
#include <exception>
#include <memory>
#include <mutex>
#include <string>

#include "blocks.h"
#include "radio.h"

#ifdef __APPLE__
#include <CoreFoundation/CoreFoundation.h>
#include <CoreVideo/CoreVideo.h>
#endif

struct FpvSdr {
  std::unique_ptr<kp::Radio> radio;
  FpvSdrFrameFn cb = nullptr;
  void *user = nullptr;
#ifdef __APPLE__
  // Shared by Kepyur's analog and HDZero decode threads (a retune can
  // overlap a conversion), so the pool is only touched under this lock.
  std::mutex pool_mutex;
  CVPixelBufferPoolRef pool = nullptr;
  int pool_w = 0, pool_h = 0;
#endif
};

namespace {

void copy_err(char *err, size_t len, const char *msg) {
  if (!err || len == 0) return;
  std::snprintf(err, len, "%s", msg);
}

#ifdef __APPLE__
CVPixelBufferPoolRef make_pool(int w, int h) {
  CFMutableDictionaryRef attrs =
      CFDictionaryCreateMutable(nullptr, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
  CFDictionaryRef empty =
      CFDictionaryCreate(nullptr, nullptr, nullptr, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
  OSType fmt = kCVPixelFormatType_32BGRA;
  CFNumberRef nw = CFNumberCreate(nullptr, kCFNumberIntType, &w);
  CFNumberRef nh = CFNumberCreate(nullptr, kCFNumberIntType, &h);
  CFNumberRef nf = CFNumberCreate(nullptr, kCFNumberSInt32Type, &fmt);
  CFDictionarySetValue(attrs, kCVPixelBufferWidthKey, nw);
  CFDictionarySetValue(attrs, kCVPixelBufferHeightKey, nh);
  CFDictionarySetValue(attrs, kCVPixelBufferPixelFormatTypeKey, nf);
  CFDictionarySetValue(attrs, kCVPixelBufferIOSurfacePropertiesKey, empty);
  CFDictionarySetValue(attrs, kCVPixelBufferMetalCompatibilityKey, kCFBooleanTrue);
  CVPixelBufferPoolRef pool = nullptr;
  CVPixelBufferPoolCreate(nullptr, nullptr, attrs, &pool);
  CFRelease(nw);
  CFRelease(nh);
  CFRelease(nf);
  CFRelease(empty);
  CFRelease(attrs);
  return pool;
}

// Kepyur pictures are R,G,B,0 bytes; Flutter's macOS texture wants BGRA with
// opaque alpha. One pass, a few hundred microseconds for 720 x 484.
void *to_pixel_buffer(FpvSdr *s, const kp::Frame &f) {
  std::lock_guard<std::mutex> lock(s->pool_mutex);
  if (!s->pool || s->pool_w != f.width || s->pool_h != f.height) {
    if (s->pool) CVPixelBufferPoolRelease(s->pool);
    s->pool = make_pool(f.width, f.height);
    s->pool_w = f.width;
    s->pool_h = f.height;
  }
  if (!s->pool) return nullptr;
  CVPixelBufferRef pb = nullptr;
  if (CVPixelBufferPoolCreatePixelBuffer(nullptr, s->pool, &pb) != kCVReturnSuccess) return nullptr;
  CVPixelBufferLockBaseAddress(pb, 0);
  auto *dst = static_cast<uint8_t *>(CVPixelBufferGetBaseAddress(pb));
  const size_t dst_row = CVPixelBufferGetBytesPerRow(pb);
  const size_t src_row = static_cast<size_t>(f.width) * 4;
  for (int y = 0; y < f.height; y++) {
    const uint8_t *in = f.data + y * src_row;
    uint8_t *out = dst + y * dst_row;
    for (int x = 0; x < f.width; x++, in += 4, out += 4) {
      out[0] = in[2];
      out[1] = in[1];
      out[2] = in[0];
      out[3] = 255;
    }
  }
  CVPixelBufferUnlockBaseAddress(pb, 0);
  return pb;
}
#endif

}  // namespace

extern "C" {

FpvSdr *fpv_sdr_new(FpvSdrFrameFn cb, void *user) {
  auto *s = new (std::nothrow) FpvSdr();
  if (!s) return nullptr;
  s->cb = cb;
  s->user = user;
  try {
    s->radio = std::make_unique<kp::Radio>([s](const kp::Frame &f) {
      if (!f.finished() || !s->cb) return;  // whole pictures only (strips are off)
#ifdef __APPLE__
      void *buf = to_pixel_buffer(s, f);
      if (buf) s->cb(s->user, buf, f.width, f.height, f.std ? FPV_SDR_KIND_ANALOG : FPV_SDR_KIND_HDZ);
#endif
    });
  } catch (...) {
    delete s;
    return nullptr;
  }
  return s;
}

void fpv_sdr_free(FpvSdr *s) {
  if (!s) return;
  try {
    if (s->radio && s->radio->is_open()) s->radio->close();
  } catch (...) {
  }
  try {
    s->radio.reset();  // joins Kepyur's threads; no callback after this
  } catch (...) {
  }
#ifdef __APPLE__
  if (s->pool) CVPixelBufferPoolRelease(s->pool);
#endif
  delete s;
}

int32_t fpv_sdr_open(FpvSdr *s, char *err, size_t err_len) {
  try {
    s->radio->open(-1);  // the first RTL8812BU on the bus
    return 0;
  } catch (const std::exception &e) {
    copy_err(err, err_len, e.what());
  } catch (...) {
    copy_err(err, err_len, "could not open the SDR adapter");
  }
  return -1;
}

void fpv_sdr_close(FpvSdr *s) {
  try {
    s->radio->close();
  } catch (...) {
  }
}

// No C++ exception may cross the C ABI (std::mutex locking can throw).
int32_t fpv_sdr_is_open(FpvSdr *s) {
  try {
    return s->radio->is_open() ? 1 : 0;
  } catch (...) {
    return 0;
  }
}

static kp::Kind kind_of(int32_t k) { return k == FPV_SDR_KIND_HDZ ? kp::Kind::Hdz : kp::Kind::Analog; }

void fpv_sdr_scan(FpvSdr *s, int32_t systems, double prefer_hz, int32_t prefer_kind) {
  try {
    s->radio->scan(systems, prefer_hz, kind_of(prefer_kind));
  } catch (...) {
  }
}
void fpv_sdr_stop_scan(FpvSdr *s) {
  try {
    s->radio->stop_scan();
  } catch (...) {
  }
}
void fpv_sdr_watch(FpvSdr *s, double hz, int32_t kind) {
  try {
    s->radio->watch(hz, kind_of(kind));
  } catch (...) {
  }
}
void fpv_sdr_idle(FpvSdr *s) {
  try {
    s->radio->idle();
  } catch (...) {
  }
}
void fpv_sdr_set_comb(FpvSdr *s, int32_t on) {
  try {
    s->radio->set_comb(on != 0);
  } catch (...) {
  }
}
void fpv_sdr_set_diversity(FpvSdr *s, int32_t d) {
  try {
    s->radio->set_diversity(d == FPV_SDR_DIVERSITY_COMBINE ? kp::Diversity::Combine
                            : d == FPV_SDR_DIVERSITY_BEST  ? kp::Diversity::Best
                                                           : kp::Diversity::One);
  } catch (...) {
  }
}
int32_t fpv_sdr_set_hdz_format(FpvSdr *s, const char *name) {
  try {
    hdz::Format f;
    if (!name || !hdz::parse_format(name, f)) return -1;
    s->radio->set_hdz_format(f);
    return 0;
  } catch (...) {
    return -1;
  }
}
void fpv_sdr_note_display(FpvSdr *s, double ms) {
  try {
    s->radio->note_display(ms);
  } catch (...) {
  }
}

char *fpv_sdr_status_json(FpvSdr *s) {
  try {
    const std::string j = s->radio->status_json();
    return strdup(j.c_str());
  } catch (...) {
    return strdup("{}");
  }
}
void fpv_sdr_string_free(char *str) { std::free(str); }

}  // extern "C"
