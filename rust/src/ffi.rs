// SPDX-License-Identifier: GPL-2.0-or-later
//! The C ABI of the core. Two consumers, one boundary:
//!
//! * Dart (`dart:ffi`) for the control plane: start, stop, status.
//!   Status is a small JSON document polled a few times per second.
//! * The platform texture (macOS: Swift `FlutterTexture`) for the video hot
//!   path: the decode thread publishes a retained platform buffer, the
//!   platform is notified, and Flutter's raster thread takes the newest
//!   buffer directly. Pixels are never copied, serialised or seen by Dart.
//!
//! Declared for C/Swift in `include/fpv_core.h`; keep both in sync.

use std::ffi::{c_char, c_void, CStr, CString};

use crate::api::receiver::{self, ReceiverSettings, SessionStatus};
use crate::video::presenter::FrameAvailableFn;
use crate::{PRESENTERS, SOURCE_COUNT};

fn write_err(err: *mut c_char, err_len: usize, msg: &str) {
    if err.is_null() || err_len == 0 {
        return;
    }
    let bytes = msg.as_bytes();
    let n = bytes.len().min(err_len - 1);
    // SAFETY: caller provides err_len writable bytes.
    unsafe {
        std::ptr::copy_nonoverlapping(bytes.as_ptr(), err as *mut u8, n);
        *err.add(n) = 0;
    }
}

fn opt_str(p: *const c_char) -> String {
    if p.is_null() {
        return String::new();
    }
    // SAFETY: caller passes a NUL-terminated string.
    unsafe { CStr::from_ptr(p) }.to_string_lossy().into_owned()
}

/// Start (or restart) the receiver. Returns 0 on success, -1 with a
/// readable message in `err` otherwise. `bind_address`/`source_filter` may
/// be null or empty.
#[no_mangle]
pub extern "C" fn fpv_receiver_start(
    port: u16,
    bind_address: *const c_char,
    source_filter: *const c_char,
    prefer_hardware: i32,
    keep_last_frame: i32,
    err: *mut c_char,
    err_len: usize,
) -> i32 {
    let settings = ReceiverSettings {
        port,
        bind_address: opt_str(bind_address),
        source_filter: opt_str(source_filter),
        prefer_hardware: prefer_hardware != 0,
        keep_last_frame: keep_last_frame != 0,
    };
    match std::panic::catch_unwind(|| receiver::start_receiver(settings)) {
        Ok(Ok(_)) => 0,
        Ok(Err(e)) => {
            write_err(err, err_len, &e);
            -1
        }
        Err(_) => {
            write_err(err, err_len, "internal error while starting the receiver");
            -1
        }
    }
}

/// Stop the receiver and release socket, decoder and pending picture.
#[no_mangle]
pub extern "C" fn fpv_receiver_stop() {
    let _ = std::panic::catch_unwind(receiver::stop_receiver);
}

/// Current status as JSON. Free with `fpv_string_free`.
#[no_mangle]
pub extern "C" fn fpv_receiver_status_json() -> *mut c_char {
    let json = std::panic::catch_unwind(|| status_json(&receiver::receiver_status()))
        .unwrap_or_else(|_| r#"{"state":"error","error":"internal error"}"#.to_string());
    CString::new(json).map_or(std::ptr::null_mut(), CString::into_raw)
}

/// # Safety
/// `s` must be null or a pointer returned by `fpv_receiver_status_json`,
/// freed at most once.
#[no_mangle]
pub unsafe extern "C" fn fpv_string_free(s: *mut c_char) {
    if !s.is_null() {
        // SAFETY: per the contract above.
        drop(unsafe { CString::from_raw(s) });
    }
}

/// Register (or clear, with null) the frame-available callback of one
/// source's texture (`source`: 0 = DJI, 1 = analog/HDZero). `user` must stay
/// valid until the callback is cleared. Called on that source's decode thread.
#[no_mangle]
pub extern "C" fn fpv_texture_set_frame_callback(
    source: i32,
    cb: Option<FrameAvailableFn>,
    user: *mut c_void,
) {
    // No unwinding across the C ABI (called from the platform's threads).
    let _ = std::panic::catch_unwind(|| {
        if let Some(p) = presenter(source) {
            p.set_notify(cb, user);
        }
    });
}

/// The picture to display for `source`: the newest decoded one, or the
/// previously shown one if nothing newer is pending (avoids blank display
/// frames), or null after stop. The caller receives one retain (macOS:
/// CVPixelBufferRef) and must release it; Flutter's copyPixelBuffer contract
/// does exactly that.
#[no_mangle]
pub extern "C" fn fpv_texture_take_latest(source: i32) -> *mut c_void {
    // Called on the raster thread: a panic must not unwind into the engine.
    std::panic::catch_unwind(|| {
        presenter(source)
            .and_then(|p| p.take_for_display())
            .map_or(std::ptr::null_mut(), |b| b.into_raw())
    })
    .unwrap_or(std::ptr::null_mut())
}

fn presenter(source: i32) -> Option<&'static std::sync::Arc<crate::video::presenter::Presenter>> {
    usize::try_from(source)
        .ok()
        .filter(|s| *s < SOURCE_COUNT)
        .map(|s| &PRESENTERS[s])
}

// ---- minimal JSON (flat object, no dependency) ----

fn esc(s: &str) -> String {
    let mut o = String::with_capacity(s.len() + 2);
    o.push('"');
    for c in s.chars() {
        match c {
            '"' => o.push_str("\\\""),
            '\\' => o.push_str("\\\\"),
            '\n' => o.push_str("\\n"),
            '\r' => o.push_str("\\r"),
            '\t' => o.push_str("\\t"),
            c if (c as u32) < 0x20 => o.push_str(&format!("\\u{:04x}", c as u32)),
            c => o.push(c),
        }
    }
    o.push('"');
    o
}

struct Obj(Vec<String>);

impl Obj {
    fn s(&mut self, k: &str, v: Option<&str>) {
        self.0
            .push(format!("{}:{}", esc(k), v.map_or("null".into(), esc)));
    }
    fn u(&mut self, k: &str, v: Option<u64>) {
        self.0.push(format!(
            "{}:{}",
            esc(k),
            v.map_or("null".into(), |v| v.to_string())
        ));
    }
    fn f(&mut self, k: &str, v: Option<f64>) {
        let v = v.filter(|v| v.is_finite());
        self.0.push(format!(
            "{}:{}",
            esc(k),
            v.map_or("null".into(), |v| format!("{v:.3}"))
        ));
    }
    fn b(&mut self, k: &str, v: Option<bool>) {
        self.0.push(format!(
            "{}:{}",
            esc(k),
            v.map_or("null".into(), |v| v.to_string())
        ));
    }
}

pub fn status_json(s: &SessionStatus) -> String {
    use crate::api::receiver::SessionState::*;
    let state = match s.state {
        Idle => "idle",
        Waiting => "waiting",
        Receiving => "receiving",
        Playing => "playing",
        Interrupted => "interrupted",
        Error => "error",
    };
    let mut o = Obj(Vec::new());
    o.s("state", Some(state));
    o.s("error", s.error.as_deref());
    o.s("listen_address", s.listen_address.as_deref());
    o.s("backend", Some(&s.backend));
    o.s("codec", s.codec.as_deref());
    o.u("width", s.width.map(u64::from));
    o.u("height", s.height.map(u64::from));
    o.b("hardware_decoding", s.hardware_decoding);
    o.s("pixel_format", s.pixel_format.as_deref());
    o.u("datagrams", Some(s.datagrams));
    o.u("bytes", Some(s.bytes));
    o.u("filtered_datagrams", Some(s.filtered_datagrams));
    o.f("bitrate_bps", s.bitrate_bps);
    o.f("datagram_rate", s.datagram_rate);
    o.u("access_units", Some(s.access_units));
    o.u("decoded_frames", Some(s.decoded_frames));
    o.f("decoded_fps", s.decoded_fps);
    o.u("rendered_frames", Some(s.rendered_frames));
    o.f("rendered_fps", s.rendered_fps);
    o.u("dropped_stale_frames", Some(s.dropped_stale_frames));
    o.u("reshown_frames", Some(s.reshown_frames));
    o.u("empty_display_frames", Some(s.empty_display_frames));
    o.u("corrupt_frames", Some(s.corrupt_frames));
    o.u("decode_errors", Some(s.decode_errors));
    o.u("parser_errors", Some(s.parser_errors));
    o.u("queue_depth", Some(s.queue_depth));
    o.u("queue_capacity", Some(s.queue_capacity));
    o.u("queue_overflow_datagrams", Some(s.queue_overflow_datagrams));
    o.u("late_dropped_datagrams", Some(s.late_dropped_datagrams));
    o.f("avg_decode_ms", s.avg_decode_ms);
    o.u("decoder_resets", Some(s.decoder_resets));
    o.u("ms_since_datagram", s.ms_since_datagram);
    o.u("ms_since_frame", s.ms_since_frame);
    o.u("uptime_ms", Some(s.uptime_ms));
    format!("{{{}}}", o.0.join(","))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn escapes_strings() {
        assert_eq!(esc("a\"b\\c\nd\u{1}"), "\"a\\\"b\\\\c\\nd\\u0001\"");
    }

    #[test]
    fn idle_status_json_shape() {
        let j = status_json(&receiver::receiver_status());
        assert!(j.starts_with("{\"state\":\"idle\""), "{j}");
        assert!(j.contains("\"hardware_decoding\":null"));
        assert!(j.contains("\"backend\":\"libavcodec "));
    }

    #[test]
    fn start_error_is_written_to_buffer() {
        let mut buf = [0 as c_char; 128];
        let bad = CString::new("not-an-ip").unwrap();
        let rc = fpv_receiver_start(
            3000,
            bad.as_ptr(),
            std::ptr::null(),
            1,
            1,
            buf.as_mut_ptr(),
            buf.len(),
        );
        assert_eq!(rc, -1);
        let msg = unsafe { CStr::from_ptr(buf.as_ptr()) }.to_string_lossy();
        assert!(msg.contains("Bind address"), "{msg}");
    }

    #[test]
    fn error_buffer_is_truncated_safely() {
        let mut buf = [1 as c_char; 8];
        write_err(buf.as_mut_ptr(), buf.len(), "a long message");
        assert_eq!(
            unsafe { CStr::from_ptr(buf.as_ptr()) }.to_bytes(),
            b"a long "
        );
    }
}

// ---- analog / HDZero source (Kepyur radio) ----

#[cfg(feature = "sdr")]
mod sdr_ffi {
    use super::*;
    use crate::api::sdr as api;

    /// Start the analog/HDZero receiver. Returns at once; the adapter opens
    /// in the background (status phase "opening"). watch_hz > 0 tunes that
    /// frequency (watch_kind 0 analog, 1 HDZero) instead of scanning.
    #[no_mangle]
    pub extern "C" fn fpv_sdr_session_start(
        watch_hz: f64,
        watch_kind: i32,
        diversity: i32,
        comb: i32,
        hdz_format: *const c_char,
        keep_last_frame: i32,
        err: *mut c_char,
        err_len: usize,
    ) -> i32 {
        let fmt = opt_str(hdz_format);
        let res = std::panic::catch_unwind(|| {
            api::start(
                watch_hz,
                watch_kind,
                diversity,
                comb != 0,
                &fmt,
                keep_last_frame != 0,
            )
        });
        result(res, err, err_len)
    }

    #[no_mangle]
    pub extern "C" fn fpv_sdr_session_stop() {
        let _ = std::panic::catch_unwind(api::stop);
    }

    /// Stop, then wait up to `timeout_ms` for the adapter to be closed (app exit). 1 if it was.
    #[no_mangle]
    pub extern "C" fn fpv_sdr_session_stop_and_wait(timeout_ms: u32) -> i32 {
        std::panic::catch_unwind(|| {
            api::stop_and_wait(std::time::Duration::from_millis(timeout_ms.into()))
        })
        .unwrap_or(false) as i32
    }

    /// systems: 1 analog, 2 HDZero, 3 both.
    #[no_mangle]
    pub extern "C" fn fpv_sdr_session_scan(systems: i32, err: *mut c_char, err_len: usize) -> i32 {
        result(
            std::panic::catch_unwind(|| api::scan(systems)),
            err,
            err_len,
        )
    }

    #[no_mangle]
    pub extern "C" fn fpv_sdr_session_stop_scan() {
        let _ = std::panic::catch_unwind(api::stop_scan);
    }

    #[no_mangle]
    pub extern "C" fn fpv_sdr_session_watch(
        hz: f64,
        kind: i32,
        err: *mut c_char,
        err_len: usize,
    ) -> i32 {
        result(
            std::panic::catch_unwind(|| api::watch(hz, kind)),
            err,
            err_len,
        )
    }

    /// Apply receiver options to a running session (next watch for comb and
    /// diversity, as in Kepyur).
    #[no_mangle]
    pub extern "C" fn fpv_sdr_session_configure(
        diversity: i32,
        comb: i32,
        hdz_format: *const c_char,
        err: *mut c_char,
        err_len: usize,
    ) -> i32 {
        let fmt = opt_str(hdz_format);
        result(
            std::panic::catch_unwind(|| api::configure(diversity, comb != 0, &fmt)),
            err,
            err_len,
        )
    }

    /// Status JSON (ours + Kepyur's under "radio"). Free with fpv_string_free.
    #[no_mangle]
    pub extern "C" fn fpv_sdr_session_status_json() -> *mut c_char {
        let json = std::panic::catch_unwind(api::status_json)
            .unwrap_or_else(|_| r#"{"phase":"error","error":"internal error"}"#.to_string());
        CString::new(json).map_or(std::ptr::null_mut(), CString::into_raw)
    }

    fn result(
        res: std::thread::Result<Result<(), String>>,
        err: *mut c_char,
        err_len: usize,
    ) -> i32 {
        match res {
            Ok(Ok(())) => 0,
            Ok(Err(e)) => {
                write_err(err, err_len, &e);
                -1
            }
            Err(_) => {
                write_err(err, err_len, "internal error in the analog receiver");
                -1
            }
        }
    }
}

/// Built without the `sdr` feature: the analog / HDZero entry points still
/// exist (Dart and Swift resolve them), but every call reports that the
/// receiver is not part of this build instead of crashing.
#[cfg(not(feature = "sdr"))]
mod sdr_stubs {
    use super::*;
    const MSG: &str = "This build does not include the analog / HDZero receiver.";

    #[no_mangle]
    pub extern "C" fn fpv_sdr_session_start(
        _watch_hz: f64,
        _watch_kind: i32,
        _diversity: i32,
        _comb: i32,
        _hdz_format: *const c_char,
        _keep_last_frame: i32,
        err: *mut c_char,
        err_len: usize,
    ) -> i32 {
        write_err(err, err_len, MSG);
        -1
    }
    #[no_mangle]
    pub extern "C" fn fpv_sdr_session_stop() {}
    #[no_mangle]
    pub extern "C" fn fpv_sdr_session_stop_and_wait(_timeout_ms: u32) -> i32 {
        1
    }
    #[no_mangle]
    pub extern "C" fn fpv_sdr_session_scan(_systems: i32, err: *mut c_char, err_len: usize) -> i32 {
        write_err(err, err_len, MSG);
        -1
    }
    #[no_mangle]
    pub extern "C" fn fpv_sdr_session_stop_scan() {}
    #[no_mangle]
    pub extern "C" fn fpv_sdr_session_watch(
        _hz: f64,
        _kind: i32,
        err: *mut c_char,
        err_len: usize,
    ) -> i32 {
        write_err(err, err_len, MSG);
        -1
    }
    #[no_mangle]
    pub extern "C" fn fpv_sdr_session_configure(
        _diversity: i32,
        _comb: i32,
        _hdz_format: *const c_char,
        err: *mut c_char,
        err_len: usize,
    ) -> i32 {
        write_err(err, err_len, MSG);
        -1
    }
    #[no_mangle]
    pub extern "C" fn fpv_sdr_session_status_json() -> *mut c_char {
        CString::new(r#"{"phase":"off","error":null,"frames":0,"radio":null}"#)
            .map_or(std::ptr::null_mut(), CString::into_raw)
    }
}
