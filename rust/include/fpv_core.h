/* SPDX-License-Identifier: GPL-2.0-or-later */
/* C ABI of the FPV Spectator Rust core (rust/src/ffi.rs). */
#ifndef FPV_CORE_H
#define FPV_CORE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Control plane (Dart via dart:ffi). */
int32_t fpv_receiver_start(uint16_t port, const char *bind_address, const char *source_filter,
                           int32_t prefer_hardware, char *err, size_t err_len);
void fpv_receiver_stop(void);
char *fpv_receiver_status_json(void);
void fpv_string_free(char *s);

/* Video hot path (platform texture). */
typedef void (*fpv_frame_available_fn)(void *user);
void fpv_texture_set_frame_callback(fpv_frame_available_fn cb, void *user);
/* Newest picture, else the last one shown (no blank frames), else NULL after
 * signal loss/stop. Returns a +1 retained CVPixelBufferRef (macOS). */
void *fpv_texture_take_latest(void);

#ifdef __cplusplus
}
#endif

#endif
