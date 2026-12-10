/* SPDX-License-Identifier: GPL-2.0-or-later */
/* C ABI of the FPV Spectator Rust core (rust/src/ffi.rs). */
#ifndef FPV_CORE_H
#define FPV_CORE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Source slots: one texture each. */
#define FPV_SOURCE_DJI 0
#define FPV_SOURCE_SDR 1

/* ---- DJI (Cosmostreamer raw UDP H.264), control plane (Dart) ---- */
int32_t fpv_receiver_start(uint16_t port, const char *bind_address, const char *source_filter,
                           int32_t prefer_hardware, int32_t keep_last_frame, char *err, size_t err_len);
void fpv_receiver_stop(void);
char *fpv_receiver_status_json(void);
void fpv_string_free(char *s);

/* ---- Analog / HDZero (Kepyur radio), control plane (Dart) ---- */
int32_t fpv_sdr_session_start(double watch_hz, int32_t watch_kind, int32_t diversity, int32_t comb,
                              const char *hdz_format, int32_t keep_last_frame, char *err, size_t err_len);
void fpv_sdr_session_stop(void);
/* Stop, then wait up to timeout_ms for the adapter to be closed (app exit). 1 if it was. */
int32_t fpv_sdr_session_stop_and_wait(uint32_t timeout_ms);
int32_t fpv_sdr_session_scan(int32_t systems, char *err, size_t err_len);
void fpv_sdr_session_stop_scan(void);
int32_t fpv_sdr_session_watch(double hz, int32_t kind, char *err, size_t err_len);
int32_t fpv_sdr_session_configure(int32_t diversity, int32_t comb, const char *hdz_format, char *err,
                                  size_t err_len);
char *fpv_sdr_session_status_json(void);

/* ---- Video hot path (platform textures) ---- */
typedef void (*fpv_frame_available_fn)(void *user);
void fpv_texture_set_frame_callback(int32_t source, fpv_frame_available_fn cb, void *user);
/* Newest picture, else the last one shown (no blank frames), else NULL after
 * stop. Returns a +1 retained CVPixelBufferRef (macOS). */
void *fpv_texture_take_latest(int32_t source);

#ifdef __cplusplus
}
#endif

#endif
