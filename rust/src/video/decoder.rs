// SPDX-License-Identifier: GPL-2.0-or-later
//! Safe wrapper around the C decoder shim (`native/fpv_decoder.c`).
//!
//! FFmpeg owns Annex-B parsing, access-unit assembly and decoding. This module
//! only moves bytes in and platform buffers out.

use std::ffi::{c_char, c_void, CStr};
use std::ptr::NonNull;

use super::frame::PlatformBuffer;

#[repr(C)]
struct RawDecoder {
    _private: [u8; 0],
}

#[repr(C)]
#[derive(Debug, Clone, Copy, Default)]
pub struct FrameInfo {
    pub width: i32,
    pub height: i32,
    pub hardware: i32,
    pub corrupt: i32,
    pub keyframe: i32,
    pub decode_us: i64,
    /// CoreVideo pixel format (FourCC) of the buffer, 0 if unknown.
    pub pixel_format: u32,
}

#[repr(C)]
#[derive(Debug, Clone, Copy, Default)]
pub struct PushStats {
    pub access_units: u32,
    pub frames: u32,
    pub decode_errors: u32,
    pub dropped_unsupported: u32,
}

type FrameCallback =
    unsafe extern "C" fn(user: *mut c_void, buffer: *mut c_void, info: *const FrameInfo);

extern "C" {
    fn fpv_decoder_new_with(
        prefer_hardware: i32,
        output_bgra: i32,
        err: *mut c_char,
        err_len: usize,
    ) -> *mut RawDecoder;
    fn fpv_decoder_push(
        d: *mut RawDecoder,
        data: *const u8,
        len: usize,
        cb: Option<FrameCallback>,
        user: *mut c_void,
        stats: *mut PushStats,
    ) -> i32;
    fn fpv_decoder_reset(d: *mut RawDecoder);
    fn fpv_decoder_codec_name(d: *const RawDecoder) -> *const c_char;
    fn fpv_decoder_free(d: *mut RawDecoder);
    fn fpv_decoder_backend_version() -> *const c_char;
    fn fpv_decoder_set_log_level(level: i32);
}

/// A decoded picture: a retained platform buffer plus metadata.
pub struct DecodedFrame {
    pub buffer: PlatformBuffer,
    pub info: FrameInfo,
}

pub struct H264Decoder {
    raw: NonNull<RawDecoder>,
}

// The decoder is created, driven and dropped by a single thread at a time.
unsafe impl Send for H264Decoder {}

impl H264Decoder {
    pub fn new(prefer_hardware: bool) -> Result<Self, String> {
        Self::with_output(prefer_hardware, false)
    }

    /// `output_bgra`: experimental decoder-side colour conversion (see
    /// `fpv_decoder_new_with`). Off unless explicitly requested.
    pub fn with_output(prefer_hardware: bool, output_bgra: bool) -> Result<Self, String> {
        let mut err = [0 as c_char; 256];
        // SAFETY: err is a valid writable buffer of the given length.
        let raw = unsafe {
            fpv_decoder_new_with(
                prefer_hardware as i32,
                output_bgra as i32,
                err.as_mut_ptr(),
                err.len(),
            )
        };
        match NonNull::new(raw) {
            Some(raw) => Ok(Self { raw }),
            None => {
                // SAFETY: the shim always NUL-terminates within err_len.
                let msg = unsafe { CStr::from_ptr(err.as_ptr()) }
                    .to_string_lossy()
                    .into_owned();
                Err(if msg.is_empty() {
                    "decoder initialisation failed".into()
                } else {
                    msg
                })
            }
        }
    }

    /// Feed bytes in arrival order; `on_frame` is called for every picture.
    pub fn push<F: FnMut(DecodedFrame)>(
        &mut self,
        data: &[u8],
        mut on_frame: F,
    ) -> Result<PushStats, i32> {
        unsafe extern "C" fn trampoline<G: FnMut(DecodedFrame)>(
            user: *mut c_void,
            buffer: *mut c_void,
            info: *const FrameInfo,
        ) {
            // SAFETY: user is the &mut F passed below, live for the push call;
            // buffer is a +1 retained reference whose ownership moves to us.
            let f = &mut *(user as *mut G);
            if let Some(buffer) = PlatformBuffer::from_retained(buffer) {
                f(DecodedFrame {
                    buffer,
                    info: *info,
                });
            }
        }
        let mut stats = PushStats::default();
        // SAFETY: raw is valid; data/len describe a live slice; the callback
        // and user pointer stay valid for the duration of the call.
        let rc = unsafe {
            fpv_decoder_push(
                self.raw.as_ptr(),
                data.as_ptr(),
                data.len(),
                Some(trampoline::<F>),
                &mut on_frame as *mut F as *mut c_void,
                &mut stats,
            )
        };
        if rc < 0 {
            Err(rc)
        } else {
            Ok(stats)
        }
    }

    /// Discard parser and reference state; decoding restarts at the next
    /// decodable random-access point supplied by the stream.
    pub fn reset(&mut self) {
        // SAFETY: raw is valid.
        unsafe { fpv_decoder_reset(self.raw.as_ptr()) }
    }

    pub fn codec_name(&self) -> String {
        // SAFETY: returns static storage.
        unsafe { CStr::from_ptr(fpv_decoder_codec_name(self.raw.as_ptr())) }
            .to_string_lossy()
            .into_owned()
    }
}

impl Drop for H264Decoder {
    fn drop(&mut self) {
        // SAFETY: raw came from fpv_decoder_new and is freed exactly once.
        unsafe { fpv_decoder_free(self.raw.as_ptr()) }
    }
}

pub fn backend_version() -> String {
    // SAFETY: static storage.
    unsafe { CStr::from_ptr(fpv_decoder_backend_version()) }
        .to_string_lossy()
        .into_owned()
}

/// Silence FFmpeg's stderr logging below the given av_log level
/// (16 = AV_LOG_ERROR, -8 = AV_LOG_QUIET). Errors are counted in stats instead.
pub fn set_backend_log_level(level: i32) {
    // SAFETY: plain setter.
    unsafe { fpv_decoder_set_log_level(level) }
}

/// FourCC as text (e.g. "420v", "BGRA"), None if unknown.
pub fn fourcc_name(code: u32) -> Option<String> {
    (code != 0).then(|| {
        code.to_be_bytes()
            .iter()
            .map(|&b| if b.is_ascii_graphic() { b as char } else { '?' })
            .collect()
    })
}

/// Environment switch for the colour A/B test: `NOBAIR_DJI_COLOUR=bgra`
/// selects decoder-side conversion. Anything else keeps NV12 (validated).
pub fn bgra_requested() -> bool {
    std::env::var("NOBAIR_DJI_COLOUR").is_ok_and(|v| v.eq_ignore_ascii_case("bgra"))
}
