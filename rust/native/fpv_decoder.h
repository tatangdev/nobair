/* SPDX-License-Identifier: GPL-2.0-or-later */
/*
 * fpv_decoder: narrow C boundary around libavcodec for live H.264.
 *
 * Responsibilities kept inside FFmpeg (not reimplemented):
 *   Annex-B byte-stream parsing and access-unit assembly (av_parser_parse2),
 *   SPS/PPS handling, decoder reference state, error concealment,
 *   VideoToolbox hardware decoding (via the FFmpeg hwaccel).
 *
 * The caller owns networking. Bytes are pushed in arrival order; every
 * decoded picture is delivered through a callback as a retained,
 * platform GPU-compatible buffer (macOS: IOSurface-backed CVPixelBufferRef,
 * NV12). The callback receiver owns that reference and must release it
 * with fpv_buffer_release().
 *
 * Not thread-safe: one decoder is driven by one thread.
 */
#ifndef FPV_DECODER_H
#define FPV_DECODER_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct FpvDecoder FpvDecoder;

typedef struct FpvFrameInfo {
    int32_t width;
    int32_t height;
    /* 1 when the picture came out of the hardware decoder without a CPU copy. */
    int32_t hardware;
    /* 1 when FFmpeg flagged the picture as possibly corrupt (concealed errors). */
    int32_t corrupt;
    int32_t keyframe;
    /* Wall time spent inside avcodec_send_packet/receive_frame for the access
     * unit that produced this picture, microseconds. */
    int64_t decode_us;
    /* CoreVideo pixel format of the buffer ('420v', '420f' or 'BGRA'), 0 if unknown. */
    uint32_t pixel_format;
} FpvFrameInfo;

typedef struct FpvPushStats {
    uint32_t access_units;    /* complete access units produced by the parser */
    uint32_t frames;          /* pictures delivered to the callback */
    uint32_t decode_errors;   /* send/receive errors other than EAGAIN/EOF */
    uint32_t dropped_unsupported; /* decoded but in a format we cannot present */
} FpvPushStats;

/* buffer: retained platform buffer (macOS: CVPixelBufferRef). Ownership moves
 * to the callee. */
typedef void (*FpvFrameCallback)(void *user, void *buffer, const FpvFrameInfo *info);

/* prefer_hardware: 1 = request VideoToolbox (falls back to software if the
 * hwaccel cannot be created or rejects the stream), 0 = software only.
 * Returns NULL on failure and writes a message to err. */
FpvDecoder *fpv_decoder_new(int32_t prefer_hardware, char *err, size_t err_len);

/* As fpv_decoder_new. With output_bgra, each hardware-decoded NV12 picture is
 * converted on the GPU (VTPixelTransferSession) to BGRA using the colour
 * matrix the stream signals (e.g. BT.709), instead of letting Flutter convert
 * NV12 with BT.601. EXPERIMENTAL, off by default until a hardware A/B
 * (docs/architecture/hardware-validation.md). Falls back to NV12 per picture
 * if the conversion fails. */
FpvDecoder *fpv_decoder_new_with(int32_t prefer_hardware, int32_t output_bgra, char *err,
                                 size_t err_len);

/* Feed raw Annex-B bytes in arrival order. Returns 0, or a negative AVERROR
 * for unrecoverable parser failure. Counters are added to *stats. */
int32_t fpv_decoder_push(FpvDecoder *d, const uint8_t *data, size_t len,
                         FpvFrameCallback cb, void *user, FpvPushStats *stats);

/* Drop parser and decoder state (after an interruption). The next picture
 * will be produced once the stream supplies parameter sets and a decodable
 * picture again. */
void fpv_decoder_reset(FpvDecoder *d);

/* 1 if the hardware decoder produced the most recent picture. */
int32_t fpv_decoder_hardware_active(const FpvDecoder *d);

/* Human-readable codec name for diagnostics ("h264"). Static storage. */
const char *fpv_decoder_codec_name(const FpvDecoder *d);

void fpv_decoder_free(FpvDecoder *d);

void fpv_buffer_retain(void *buffer);
void fpv_buffer_release(void *buffer);

/* Test/diagnostic helpers: create an empty IOSurface-backed NV12 buffer
 * (+1 retained) and read a buffer's retain count. */
void *fpv_buffer_create_for_test(int32_t width, int32_t height);
long fpv_buffer_retain_count(void *buffer);

/* Set FFmpeg av_log level (AV_LOG_* values). Process-wide. */
void fpv_decoder_set_log_level(int32_t level);

/* "libavcodec 63.24.100" style version string. Static storage. */
const char *fpv_decoder_backend_version(void);

#ifdef __cplusplus
}
#endif

#endif
