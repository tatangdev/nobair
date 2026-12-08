/* SPDX-License-Identifier: GPL-2.0-or-later */
/*
 * fpv_decoder.c: see fpv_decoder.h.
 *
 * Mirrors what the known-good reference does
 *   ffplay -f h264 -fflags nobuffer -flags low_delay -framedrop
 *          -probesize 32 -analyzeduration 0 udp://0.0.0.0:3000
 * minus the demuxer/protocol layers (the caller owns the socket):
 *   raw h264 demuxer  -> av_parser_parse2 on the byte stream
 *   -flags low_delay  -> AV_CODEC_FLAG_LOW_DELAY (also disables frame threading)
 *   probing options   -> not applicable, there is no probing step
 *   -framedrop        -> done by the presenter (latest-frame mailbox)
 */
#include "fpv_decoder.h"

#include <libavcodec/avcodec.h>
#include <libavutil/error.h>
#include <libavutil/hwcontext.h>
#include <libavutil/log.h>
#include <libavutil/pixdesc.h>
#include <libavutil/time.h>
#include <stdio.h>
#include <string.h>

#ifdef __APPLE__
#include <CoreFoundation/CoreFoundation.h>
#include <CoreVideo/CoreVideo.h>
#endif

struct FpvDecoder {
    const AVCodec *codec;
    AVCodecContext *ctx;
    AVCodecParserContext *parser;
    AVPacket *pkt;
    AVFrame *frame;
    AVBufferRef *hw_device;
    int prefer_hardware;
    int hardware_active;
#ifdef __APPLE__
    CVPixelBufferPoolRef sw_pool;
    int sw_pool_w, sw_pool_h;
    OSType sw_pool_fmt; /* video- or full-range NV12 */
#endif
};

static enum AVPixelFormat get_format(AVCodecContext *ctx, const enum AVPixelFormat *fmts) {
    FpvDecoder *d = ctx->opaque;
    if (d && d->hw_device) {
        for (const enum AVPixelFormat *p = fmts; *p != AV_PIX_FMT_NONE; p++) {
            if (*p == AV_PIX_FMT_VIDEOTOOLBOX) return *p;
        }
    }
    /* No hwaccel offered (or it failed and FFmpeg re-asked without it). */
    return avcodec_default_get_format(ctx, fmts);
}

static void set_err(char *err, size_t err_len, const char *msg, int code) {
    if (!err || err_len == 0) return;
    if (code) {
        char buf[AV_ERROR_MAX_STRING_SIZE] = {0};
        av_strerror(code, buf, sizeof buf);
        snprintf(err, err_len, "%s: %s", msg, buf);
    } else {
        snprintf(err, err_len, "%s", msg);
    }
}

static int open_codec(FpvDecoder *d, char *err, size_t err_len) {
    d->ctx = avcodec_alloc_context3(d->codec);
    if (!d->ctx) {
        set_err(err, err_len, "avcodec_alloc_context3 failed", 0);
        return -1;
    }
    d->ctx->opaque = d;
    d->ctx->get_format = get_format;
    d->ctx->flags |= AV_CODEC_FLAG_LOW_DELAY;
    /* Slice threads only: frame threading adds one frame of latency per thread. */
    d->ctx->thread_type = FF_THREAD_SLICE;
    d->ctx->thread_count = 0;
    if (d->hw_device) d->ctx->hw_device_ctx = av_buffer_ref(d->hw_device);
    int rc = avcodec_open2(d->ctx, d->codec, NULL);
    if (rc < 0) {
        set_err(err, err_len, "avcodec_open2 failed", rc);
        return rc;
    }
    return 0;
}

FpvDecoder *fpv_decoder_new(int32_t prefer_hardware, char *err, size_t err_len) {
    FpvDecoder *d = av_mallocz(sizeof *d);
    if (!d) {
        set_err(err, err_len, "out of memory", 0);
        return NULL;
    }
    d->prefer_hardware = prefer_hardware;
    d->codec = avcodec_find_decoder(AV_CODEC_ID_H264);
    if (!d->codec) {
        set_err(err, err_len, "libavcodec was built without an H.264 decoder", 0);
        goto fail;
    }
    d->parser = av_parser_init(AV_CODEC_ID_H264);
    if (!d->parser) {
        set_err(err, err_len, "libavcodec was built without the H.264 parser", 0);
        goto fail;
    }
    if (prefer_hardware) {
#ifdef __APPLE__
        if (av_hwdevice_ctx_create(&d->hw_device, AV_HWDEVICE_TYPE_VIDEOTOOLBOX, NULL, NULL, 0) < 0)
            d->hw_device = NULL; /* software fallback, reported via hardware_active */
#endif
    }
    if (open_codec(d, err, err_len) < 0) goto fail;
    d->pkt = av_packet_alloc();
    d->frame = av_frame_alloc();
    if (!d->pkt || !d->frame) {
        set_err(err, err_len, "out of memory", 0);
        goto fail;
    }
    return d;
fail:
    fpv_decoder_free(d);
    return NULL;
}

#ifdef __APPLE__
/* Software fallback: copy planar 4:2:0 into an IOSurface-backed NV12 buffer so
 * the presenter path is identical. This is a CPU copy and is reported as
 * hardware=0. */
static CVPixelBufferRef sw_to_pixel_buffer(FpvDecoder *d, const AVFrame *f) {
    if (f->format != AV_PIX_FMT_YUV420P && f->format != AV_PIX_FMT_YUVJ420P) return NULL;
    int full = f->format == AV_PIX_FMT_YUVJ420P || f->color_range == AVCOL_RANGE_JPEG;
    OSType fmt = full ? kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
                      : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange;
    if (!d->sw_pool || d->sw_pool_w != f->width || d->sw_pool_h != f->height || d->sw_pool_fmt != fmt) {
        if (d->sw_pool) CVPixelBufferPoolRelease(d->sw_pool);
        d->sw_pool = NULL;
        CFMutableDictionaryRef attrs = CFDictionaryCreateMutable(
            NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        CFDictionaryRef empty = CFDictionaryCreate(NULL, NULL, NULL, 0,
            &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        int w = f->width, h = f->height;
        CFNumberRef nw = CFNumberCreate(NULL, kCFNumberIntType, &w);
        CFNumberRef nh = CFNumberCreate(NULL, kCFNumberIntType, &h);
        CFNumberRef nf = CFNumberCreate(NULL, kCFNumberSInt32Type, &fmt);
        CFDictionarySetValue(attrs, kCVPixelBufferWidthKey, nw);
        CFDictionarySetValue(attrs, kCVPixelBufferHeightKey, nh);
        CFDictionarySetValue(attrs, kCVPixelBufferPixelFormatTypeKey, nf);
        CFDictionarySetValue(attrs, kCVPixelBufferIOSurfacePropertiesKey, empty);
        CFDictionarySetValue(attrs, kCVPixelBufferMetalCompatibilityKey, kCFBooleanTrue);
        CVPixelBufferPoolCreate(NULL, NULL, attrs, &d->sw_pool);
        CFRelease(nw); CFRelease(nh); CFRelease(nf); CFRelease(empty); CFRelease(attrs);
        d->sw_pool_w = f->width;
        d->sw_pool_h = f->height;
        d->sw_pool_fmt = fmt;
        if (!d->sw_pool) return NULL;
    }
    CVPixelBufferRef pb = NULL;
    if (CVPixelBufferPoolCreatePixelBuffer(NULL, d->sw_pool, &pb) != kCVReturnSuccess) return NULL;
    CVPixelBufferLockBaseAddress(pb, 0);
    uint8_t *y = CVPixelBufferGetBaseAddressOfPlane(pb, 0);
    size_t ys = CVPixelBufferGetBytesPerRowOfPlane(pb, 0);
    for (int r = 0; r < f->height; r++)
        memcpy(y + r * ys, f->data[0] + r * f->linesize[0], f->width);
    uint8_t *uv = CVPixelBufferGetBaseAddressOfPlane(pb, 1);
    size_t uvs = CVPixelBufferGetBytesPerRowOfPlane(pb, 1);
    int cw = (f->width + 1) / 2, ch = (f->height + 1) / 2;
    for (int r = 0; r < ch; r++) {
        const uint8_t *u = f->data[1] + r * f->linesize[1];
        const uint8_t *v = f->data[2] + r * f->linesize[2];
        uint8_t *dst = uv + r * uvs;
        for (int c = 0; c < cw; c++) {
            dst[2 * c] = u[c];
            dst[2 * c + 1] = v[c];
        }
    }
    CVPixelBufferUnlockBaseAddress(pb, 0);
    return pb;
}
#endif

static void drain(FpvDecoder *d, int64_t decode_us, FpvFrameCallback cb, void *user,
                  FpvPushStats *st) {
    for (;;) {
        int64_t t0 = av_gettime_relative();
        int rc = avcodec_receive_frame(d->ctx, d->frame);
        decode_us += av_gettime_relative() - t0;
        if (rc == AVERROR(EAGAIN) || rc == AVERROR_EOF) return;
        if (rc < 0) {
            st->decode_errors++;
            return;
        }
        FpvFrameInfo info = {
            .width = d->frame->width,
            .height = d->frame->height,
            .corrupt = (d->frame->flags & AV_FRAME_FLAG_CORRUPT) != 0,
            .keyframe = (d->frame->flags & AV_FRAME_FLAG_KEY) != 0,
            .decode_us = decode_us,
        };
        void *buffer = NULL;
#ifdef __APPLE__
        if (d->frame->format == AV_PIX_FMT_VIDEOTOOLBOX) {
            CVPixelBufferRef pb = (CVPixelBufferRef)d->frame->data[3];
            if (pb) buffer = (void *)CVPixelBufferRetain(pb);
            info.hardware = 1;
        } else {
            buffer = (void *)sw_to_pixel_buffer(d, d->frame);
            info.hardware = 0;
        }
#endif
        d->hardware_active = info.hardware;
        av_frame_unref(d->frame);
        decode_us = 0;
        if (!buffer) {
            st->dropped_unsupported++;
            continue;
        }
        st->frames++;
        if (cb) cb(user, buffer, &info);
        else fpv_buffer_release(buffer);
    }
}

int32_t fpv_decoder_push(FpvDecoder *d, const uint8_t *data, size_t len,
                         FpvFrameCallback cb, void *user, FpvPushStats *st) {
    FpvPushStats local = {0};
    if (!st) st = &local;
    if (!d || !d->parser) return AVERROR(ENOMEM); /* parser re-init failed in reset */
    while (len > 0) {
        uint8_t *out = NULL;
        int out_size = 0;
        int used = av_parser_parse2(d->parser, d->ctx, &out, &out_size, data, (int)len,
                                    AV_NOPTS_VALUE, AV_NOPTS_VALUE, 0);
        if (used < 0) return used;
        data += used;
        len -= (size_t)used;
        if (out_size <= 0) continue;
        st->access_units++;
        d->pkt->data = out;
        d->pkt->size = out_size;
        int64_t t0 = av_gettime_relative();
        int rc = avcodec_send_packet(d->ctx, d->pkt);
        int64_t spent = av_gettime_relative() - t0;
        if (rc == AVERROR(EAGAIN)) {
            /* Decoder full: pull frames out, then retry once. */
            drain(d, spent, cb, user, st);
            spent = 0;
            rc = avcodec_send_packet(d->ctx, d->pkt);
        }
        /* A second EAGAIN also means this access unit was not decoded. */
        if (rc < 0) st->decode_errors++;
        drain(d, spent, cb, user, st);
    }
    return 0;
}

void fpv_decoder_reset(FpvDecoder *d) {
    if (!d) return;
    if (d->parser) av_parser_close(d->parser);
    d->parser = av_parser_init(AV_CODEC_ID_H264);
    if (d->ctx) avcodec_flush_buffers(d->ctx);
}

int32_t fpv_decoder_hardware_active(const FpvDecoder *d) { return d ? d->hardware_active : 0; }

const char *fpv_decoder_codec_name(const FpvDecoder *d) {
    return (d && d->codec) ? d->codec->name : "none";
}

void fpv_decoder_free(FpvDecoder *d) {
    if (!d) return;
    if (d->parser) av_parser_close(d->parser);
    avcodec_free_context(&d->ctx);
    av_packet_free(&d->pkt);
    av_frame_free(&d->frame);
    av_buffer_unref(&d->hw_device);
#ifdef __APPLE__
    if (d->sw_pool) CVPixelBufferPoolRelease(d->sw_pool);
#endif
    av_free(d);
}

void fpv_buffer_retain(void *buffer) {
#ifdef __APPLE__
    if (buffer) CVPixelBufferRetain((CVPixelBufferRef)buffer);
#endif
}

void fpv_buffer_release(void *buffer) {
#ifdef __APPLE__
    if (buffer) CVPixelBufferRelease((CVPixelBufferRef)buffer);
#endif
}

const char *fpv_decoder_backend_version(void) {
    static char buf[64];
    unsigned v = avcodec_version();
    snprintf(buf, sizeof buf, "libavcodec %u.%u.%u", v >> 16, (v >> 8) & 0xff, v & 0xff);
    return buf;
}

void fpv_decoder_set_log_level(int32_t level) { av_log_set_level(level); }

void *fpv_buffer_create_for_test(int32_t width, int32_t height) {
#ifdef __APPLE__
    CVPixelBufferRef pb = NULL;
    const void *keys[] = {kCVPixelBufferIOSurfacePropertiesKey};
    CFDictionaryRef empty = CFDictionaryCreate(NULL, NULL, NULL, 0,
        &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    const void *vals[] = {empty};
    CFDictionaryRef attrs = CFDictionaryCreate(NULL, keys, vals, 1,
        &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CVPixelBufferCreate(NULL, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                        attrs, &pb);
    CFRelease(attrs);
    CFRelease(empty);
    return pb;
#else
    (void)width; (void)height;
    return NULL;
#endif
}

long fpv_buffer_retain_count(void *buffer) {
#ifdef __APPLE__
    return buffer ? (long)CFGetRetainCount((CFTypeRef)buffer) : 0;
#else
    (void)buffer;
    return 0;
#endif
}
