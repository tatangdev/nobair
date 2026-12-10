/* SPDX-License-Identifier: GPL-2.0-or-later */
/* fpv_sdr: narrow C boundary around Kepyur's kp::Radio (analog FPV receiver
 * on an RTL8812BU USB Wi-Fi adapter used as an SDR). Analog only: Kepyur is
 * built with KP_HDZ=0 (no HDZero, user decision 2026-12-10: no hardware to
 * test it).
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

enum { FPV_SDR_DIVERSITY_ONE = 0, FPV_SDR_DIVERSITY_COMBINE = 1, FPV_SDR_DIVERSITY_BEST = 2 };

/* buffer: +1 retained platform buffer (macOS CVPixelBufferRef, BGRA); the
 * callee owns it. Called on Kepyur's decode thread. */
typedef void (*FpvSdrFrameFn)(void *user, void *buffer, int32_t width, int32_t height);

FpvSdr *fpv_sdr_new(FpvSdrFrameFn cb, void *user);
void fpv_sdr_free(FpvSdr *s);

/* Blocking (about 5 s chip bring-up). 0 on success, -1 with a readable
 * message in err (e.g. no adapter found). */
int32_t fpv_sdr_open(FpvSdr *s, char *err, size_t err_len);
void fpv_sdr_close(FpvSdr *s);
int32_t fpv_sdr_is_open(FpvSdr *s);
// 1 if the open adapter streams over USB 3 (analog needs it: 20 MS/s), else 0.
int32_t fpv_sdr_is_usb3(FpvSdr *s);
// 1 if a supported adapter is on the USB bus (open or not), else 0. Enumerates only; never opens it.
int32_t fpv_sdr_adapter_present(void);

/* Scan the analog bands, then watch the best channel found. */
void fpv_sdr_scan(FpvSdr *s);
void fpv_sdr_stop_scan(FpvSdr *s);
void fpv_sdr_watch(FpvSdr *s, double hz);
void fpv_sdr_idle(FpvSdr *s);

void fpv_sdr_set_comb(FpvSdr *s, int32_t on);
void fpv_sdr_set_diversity(FpvSdr *s, int32_t diversity);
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
