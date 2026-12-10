/* SPDX-License-Identifier: GPL-2.0-or-later */
/* fpv_sdr: narrow C boundary around Kepyur's kp::Radio (analog FPV + HDZero
 * receiver on an RTL8812BU USB Wi-Fi adapter used as an SDR).
 *
 * Kepyur owns the adapter (wifi-sdr + devourer over libusb), scanning,
 * demodulation and decoding. This layer only translates calls, returns
 * status JSON, and converts each finished picture into a retained,
 * IOSurface-backed BGRA CVPixelBuffer (macOS) for the platform texture. */
#ifndef FPV_SDR_H
#define FPV_SDR_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct FpvSdr FpvSdr;

enum { FPV_SDR_SCAN_ANALOG = 1, FPV_SDR_SCAN_HDZ = 2, FPV_SDR_SCAN_BOTH = 3 };
enum { FPV_SDR_KIND_ANALOG = 0, FPV_SDR_KIND_HDZ = 1 };
enum { FPV_SDR_DIVERSITY_ONE = 0, FPV_SDR_DIVERSITY_COMBINE = 1, FPV_SDR_DIVERSITY_BEST = 2 };

/* buffer: +1 retained platform buffer (macOS CVPixelBufferRef, BGRA); the
 * callee owns it. kind: FPV_SDR_KIND_*. Called on Kepyur's decode thread. */
typedef void (*FpvSdrFrameFn)(void *user, void *buffer, int32_t width, int32_t height, int32_t kind);

FpvSdr *fpv_sdr_new(FpvSdrFrameFn cb, void *user);
void fpv_sdr_free(FpvSdr *s);

/* Blocking (about 5 s chip bring-up). 0 on success, -1 with a readable
 * message in err (e.g. no adapter found). */
int32_t fpv_sdr_open(FpvSdr *s, char *err, size_t err_len);
void fpv_sdr_close(FpvSdr *s);
int32_t fpv_sdr_is_open(FpvSdr *s);
// 1 if the open adapter streams over USB 3 (analog and HDZero need it), else 0.
int32_t fpv_sdr_is_usb3(FpvSdr *s);
// 1 if a supported adapter is on the USB bus (open or not), else 0. Enumerates only; never opens it.
int32_t fpv_sdr_adapter_present(void);

/* systems: FPV_SDR_SCAN_*; prefer_hz 0 = keep watching the current one. */
void fpv_sdr_scan(FpvSdr *s, int32_t systems, double prefer_hz, int32_t prefer_kind);
void fpv_sdr_stop_scan(FpvSdr *s);
void fpv_sdr_watch(FpvSdr *s, double hz, int32_t kind);
void fpv_sdr_idle(FpvSdr *s);

void fpv_sdr_set_comb(FpvSdr *s, int32_t on);
void fpv_sdr_set_diversity(FpvSdr *s, int32_t diversity);
/* "auto", "legacy", "720p60", "540p90", "540p60" (Kepyur names). -1 if unknown. */
int32_t fpv_sdr_set_hdz_format(FpvSdr *s, const char *name);
/* Report how long the app took to show a frame (ms), included in latency. */
void fpv_sdr_note_display(FpvSdr *s, double ms);

/* Kepyur's status document (mode, watch, scan, pilots, usb...). Free with
 * fpv_sdr_string_free. */
char *fpv_sdr_status_json(FpvSdr *s);
void fpv_sdr_string_free(char *str);

#ifdef __cplusplus
}
#endif
#endif
