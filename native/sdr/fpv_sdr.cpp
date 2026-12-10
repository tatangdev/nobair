// SPDX-License-Identifier: GPL-2.0-or-later
// See fpv_sdr.h. Wraps kp::Radio from Kepyur (GPL-2.0, github.com/gilankpam/kepyur,
// pinned as third_party/kepyur).
#include "fpv_sdr.h"

#include <chrono>
#include <cstdlib>
#include <cstring>
#include <exception>
#include <future>
#include <memory>
#include <mutex>
#include <string>
#include <thread>

#include <libusb.h>

#include "blocks.h"
#include "log.h"
#include "radio.h"
#include "session.h"
#include "usbmode.h"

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

namespace {

struct Found {
  int bus = -1;
  int speed = LIBUSB_SPEED_UNKNOWN;
  std::string port;  // "1" or "1.3"
};

// The first RTL8812BU on the bus (any of wifi-sdr's known vendor ids).
// One libusb context for the life of the process, never exited.
//
// libusb's macOS backend runs one hotplug thread while any context exists, and the libusb_exit of the last
// context stops it and waits for it (darwin_exit). wifi-sdr's request_usb3 opens and exits its own context
// right after the switch write, the moment the adapter detaches; when that was the last context, libusb_exit
// waited for the hotplug thread while the thread, handling the detach (darwin_devices_detached), waited for
// a lock libusb_exit held: a deadlock, and every libusb call after it (libusb_init here, devourer's open)
// blocked for good. Seen twice in about six switches on 2026-12-10 (sampled stacks). With this context alive
// no exit is ever the last, so the hotplug thread is never stopped mid-detach.
libusb_context *usb_context() {
  static libusb_context *const ctx = [] {
    libusb_context *c = nullptr;
    return libusb_init(&c) == 0 ? c : nullptr;
  }();
  return ctx;
}

Found find_8812bu() {
  Found f;
  libusb_context *ctx = usb_context();
  if (!ctx) return f;
  libusb_device **list = nullptr;
  const ssize_t n = libusb_get_device_list(ctx, &list);
  for (ssize_t i = 0; i < n; i++) {
    libusb_device_descriptor dd{};
    if (libusb_get_device_descriptor(list[i], &dd) != 0 ||
        wsdr::realtek_pid(dd.idVendor, dd.idProduct) != wsdr::kPid8812bu)
      continue;
    uint8_t ports[8];
    const int np = libusb_get_port_numbers(list[i], ports, 8);
    for (int k = 0; k < np; k++) f.port += (k ? "." : "") + std::to_string(ports[k]);
    f.bus = libusb_get_bus_number(list[i]);
    f.speed = libusb_get_device_speed(list[i]);
    break;
  }
  if (list) libusb_free_device_list(list, 1);
  return f;
}

// The 8812BU enumerates at USB 2 after a plug, which caps it at 5 MS/s: too slow for analog (20 MS/s) or
// HDZero (40 MS/s). As Kepyur's desktop build does before opening (web/kepyur_web.cpp, usb3()), ask it to
// switch to USB 3 with wifi-sdr's request_usb3: register writes in RAM only (nothing to efuse or flash),
// undone when the adapter loses power. It re-enumerates; wait until it is back. On a port or cable without
// USB 3 lines it returns at USB 2 and the chip will not retry until the next power cycle; open() then runs
// at USB 2 and the status reports usb3=false.
void switch_to_usb3() {
  const Found f = find_8812bu();
  if (f.bus < 0 || f.speed >= LIBUSB_SPEED_SUPER) return;
  KP_LOGI("radio: adapter at USB 2 (bus %d port %s), requesting the USB 3 switch", f.bus, f.port.c_str());
  // Bounded as a safety net: the hang once seen here was the libusb exit deadlock that usb_context() prevents.
  // Run it on its own thread, give it 5 s, and on timeout leave that thread behind and wait for the device.
  struct Result {
    wsdr::Usb3Switch r = wsdr::Usb3Switch::Failed;
    std::string detail;
  };
  std::packaged_task<Result()> task([bus = f.bus, port = f.port] {
    Result res;
    res.r = wsdr::request_usb3(wsdr::kPid8812bu, bus, port, &res.detail);
    return res;
  });
  auto fut = task.get_future();
  std::thread(std::move(task)).detach();
  if (fut.wait_for(std::chrono::seconds(5)) != std::future_status::ready) {
    KP_LOGW("radio: USB 3 switch: no return within 5 s; waiting for the adapter anyway");
  } else {
    const Result res = fut.get();
    KP_LOGI("radio: USB 3 switch: %s%s%s", wsdr::usb3_switch_name(res.r), res.detail.empty() ? "" : ": ",
            res.detail.c_str());
    if (res.r != wsdr::Usb3Switch::Requested) return;
  }
  // Wait for it to come back: at USB 3, or (a port or cable without USB 3 lines) at USB 2 after it was gone.
  using clock = std::chrono::steady_clock;
  const auto start = clock::now();
  bool gone = false;
  std::this_thread::sleep_for(std::chrono::milliseconds(500));
  while (clock::now() - start < std::chrono::seconds(6)) {
    const Found g = find_8812bu();
    if (g.bus < 0) {
      gone = true;
    } else if (g.speed >= LIBUSB_SPEED_SUPER || gone) {
      if (g.speed < LIBUSB_SPEED_SUPER) KP_LOGW("radio: USB 3 switch: the adapter came back at USB 2");
      // let the new device settle before devourer claims it
      std::this_thread::sleep_for(std::chrono::milliseconds(300));
      return;
    }
    std::this_thread::sleep_for(std::chrono::milliseconds(100));
  }
  KP_LOGW("radio: USB 3 switch: adapter not back within 6 s");
}

}  // namespace

extern "C" {

FpvSdr *fpv_sdr_new(FpvSdrFrameFn cb, void *user) {
  usb_context();  // before any other libusb context comes and goes (see usb_context)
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
    switch_to_usb3();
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

int32_t fpv_sdr_is_usb3(FpvSdr *s) {
  try {
    return s->radio->superspeed() ? 1 : 0;
  } catch (...) {
    return 0;
  }
}

int32_t fpv_sdr_adapter_present(void) {
  try {
    return find_8812bu().bus >= 0 ? 1 : 0;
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
