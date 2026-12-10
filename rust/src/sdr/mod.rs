// SPDX-License-Identifier: GPL-2.0-or-later
//! Analog / HDZero source: Kepyur's radio (third_party/kepyur, GPL-2.0)
//! behind the C bridge in native/sdr.
//!
//! Opening the adapter blocks for about 5 s (chip bring-up), so it runs on a
//! helper thread; the session reports `opening` meanwhile. After that,
//! Kepyur owns scanning and decoding on its own threads and hands finished
//! pictures to us as retained BGRA platform buffers, which go straight to
//! this source's presenter. Nothing here touches pixels.

use std::ffi::{c_char, c_void, CStr, CString};
use std::ptr::NonNull;
use std::sync::atomic::{AtomicBool, AtomicI32, AtomicU32, AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::thread::JoinHandle;
use std::time::{Duration, Instant};

use crate::diagnostics::RateWindow;
use crate::video::frame::PlatformBuffer;
use crate::video::presenter::Presenter;

#[repr(C)]
struct RawSdr {
    _private: [u8; 0],
}

type SdrFrameFn =
    unsafe extern "C" fn(user: *mut c_void, buffer: *mut c_void, w: i32, h: i32, kind: i32);

extern "C" {
    fn fpv_sdr_new(cb: Option<SdrFrameFn>, user: *mut c_void) -> *mut RawSdr;
    fn fpv_sdr_free(s: *mut RawSdr);
    fn fpv_sdr_open(s: *mut RawSdr, err: *mut c_char, err_len: usize) -> i32;
    fn fpv_sdr_close(s: *mut RawSdr);
    fn fpv_sdr_is_usb3(s: *mut RawSdr) -> i32;
    fn fpv_sdr_adapter_present() -> i32;
    fn fpv_sdr_scan(s: *mut RawSdr, systems: i32, prefer_hz: f64, prefer_kind: i32);
    fn fpv_sdr_stop_scan(s: *mut RawSdr);
    fn fpv_sdr_watch(s: *mut RawSdr, hz: f64, kind: i32);
    fn fpv_sdr_idle(s: *mut RawSdr);
    fn fpv_sdr_set_comb(s: *mut RawSdr, on: i32);
    fn fpv_sdr_set_diversity(s: *mut RawSdr, d: i32);
    fn fpv_sdr_set_hdz_format(s: *mut RawSdr, name: *const c_char) -> i32;
    fn fpv_sdr_status_json(s: *mut RawSdr) -> *mut c_char;
    fn fpv_sdr_string_free(s: *mut c_char);
}

/// Which systems a scan looks for (Kepyur's bit set).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ScanSystems {
    Analog = 1,
    Hdz = 2,
    Both = 3,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum VideoKind {
    Analog = 0,
    Hdz = 1,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Diversity {
    One = 0,
    Combine = 1,
    Best = 2,
}

/// What to do once the adapter is open.
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum StartAction {
    Scan(ScanSystems),
    Watch { hz: f64, kind: VideoKind },
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct SdrOptions {
    pub comb: bool,
    pub diversity: Diversity,
    /// Kepyur's HDZero format name: auto, legacy, 720p60, 540p90, 540p60.
    pub hdz_format: &'static str,
    pub keep_last_frame: bool,
}

impl Default for SdrOptions {
    fn default() -> Self {
        Self {
            comb: false,
            diversity: Diversity::Combine,
            hdz_format: "auto",
            keep_last_frame: true,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
enum Phase {
    Opening,
    Ready,
    Error(String),
    Stopped,
}

const NONE: u64 = u64::MAX;

/// Cleanup of a session stopped while its adapter was still opening. A new
/// session must not open the adapter until this has finished, or two radios
/// would race for the same USB device.
static REAPER: Mutex<Option<JoinHandle<()>>> = Mutex::new(None);

/// Wait up to `timeout` for the last stopped session to finish closing the adapter (app exit, so the chip is
/// left idle rather than mid-stream). True if it has.
pub fn wait_closed(timeout: Duration) -> bool {
    let t0 = Instant::now();
    loop {
        let done = REAPER
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner)
            .as_ref()
            .is_none_or(|h| h.is_finished());
        if done {
            return true;
        }
        if t0.elapsed() >= timeout {
            return false;
        }
        std::thread::sleep(Duration::from_millis(10));
    }
}

/// Shared with the frame callback (Kepyur's decode thread).
struct Inner {
    presenter: Arc<Presenter>,
    started: Instant,
    frames: AtomicU64,
    last_frame_ns: AtomicU64,
    width: AtomicU32,
    height: AtomicU32,
    /// -1 unknown, else VideoKind of the last picture.
    kind: AtomicI32,
    stopping: AtomicBool,
}

/// Watchdog over the radio's sample blocks ("banks", thousands a second while it watches or scans). Kepyur
/// has no unplug event on macOS: when the adapter goes, its reopen fails and its radio thread just ends, with
/// the last status left standing. So: blocks stopped for [`STALL_UNPLUGGED`] and the adapter is no longer on
/// the bus means unplugged; stopped for [`STALL_DEAD`] with the adapter still there means the receiver gave
/// up (Kepyur's own jam recovery waits up to 5 s between reopens, so shorter stalls are left to it).
struct Health {
    banks: u64,
    since: Instant,
    checked: Option<Instant>,
}

const STALL_UNPLUGGED: Duration = Duration::from_millis(1500);
const STALL_DEAD: Duration = Duration::from_secs(20);
const PRESENCE_EVERY: Duration = Duration::from_secs(1);

pub const UNPLUGGED: &str = "The USB adapter was unplugged. Plug it back in and press Start.";
pub const STOPPED_RECEIVING: &str =
    "The USB adapter stopped delivering samples. Unplug it, plug it back in and press Start.";
pub const ON_USB2: &str = "The adapter is connected at USB 2, which is too slow for analog or HDZero video. Use a USB 3 port and the adapter's USB 3 cable (blue), then press Start.";

impl Health {
    fn new() -> Self {
        Self {
            banks: 0,
            since: Instant::now(),
            checked: None,
        }
    }

    /// The error to show, if the radio has stopped delivering. `present` asks whether the adapter is still
    /// on the bus (an enumeration, so it is asked at most once a second).
    fn check(
        &mut self,
        radio: &str,
        now: Instant,
        present: impl FnOnce() -> bool,
    ) -> Option<&'static str> {
        let streaming = matches!(json_field_str(radio, "mode"), Some("watch" | "scan"));
        let banks = json_field_u64(radio, "banks").unwrap_or(0);
        if !streaming || banks != self.banks {
            self.banks = banks;
            self.since = now;
            self.checked = None;
            return None;
        }
        let stalled = now.duration_since(self.since);
        if stalled >= STALL_DEAD {
            return Some(STOPPED_RECEIVING);
        }
        if stalled >= STALL_UNPLUGGED
            && self
                .checked
                .is_none_or(|t| now.duration_since(t) >= PRESENCE_EVERY)
        {
            self.checked = Some(now);
            if !present() {
                return Some(UNPLUGGED);
            }
        }
        None
    }
}

/// The value of `"key":"..."` in Kepyur's flat status JSON (its first occurrence).
fn json_field_str<'a>(json: &'a str, key: &str) -> Option<&'a str> {
    let pat = format!("\"{key}\":\"");
    let i = json.find(&pat)? + pat.len();
    let rest = &json[i..];
    Some(&rest[..rest.find('"')?])
}

/// The value of `"key":123` in Kepyur's flat status JSON (its first occurrence).
fn json_field_u64(json: &str, key: &str) -> Option<u64> {
    let pat = format!("\"{key}\":");
    let i = json.find(&pat)? + pat.len();
    let digits: &str = &json[i..][..json[i..]
        .find(|c: char| !c.is_ascii_digit())
        .unwrap_or(json.len() - i)];
    digits.parse().ok()
}

/// Owned pointer to the bridge object. Only touched under `SdrSession::raw`.
struct RawHandle(NonNull<RawSdr>);
unsafe impl Send for RawHandle {}

pub struct SdrSession {
    inner: Arc<Inner>,
    /// Arc::into_raw(inner) given to the bridge as callback user data; freed
    /// after the bridge (and its threads) are gone.
    cb_user: *const Inner,
    raw: Arc<Mutex<Option<RawHandle>>>,
    phase: Arc<Mutex<Phase>>,
    opener: Option<JoinHandle<()>>,
    /// Delivered-frame rate and shown-frame rate (frames the texture took).
    rates: Mutex<(RateWindow, RateWindow)>,
    /// Presenter `taken` count when this session started.
    taken_at_start: u64,
    keep_last: bool,
    health: Mutex<Health>,
}

// cb_user is only an owned reference count, never dereferenced here.
unsafe impl Send for SdrSession {}
unsafe impl Sync for SdrSession {}

unsafe extern "C" fn on_frame(user: *mut c_void, buffer: *mut c_void, w: i32, h: i32, kind: i32) {
    // SAFETY: user is the Inner kept alive by SdrSession::cb_user until the
    // bridge is freed; buffer is +1 retained and ours.
    let inner = unsafe { &*(user as *const Inner) };
    let Some(buf) = (unsafe { PlatformBuffer::from_retained(buffer) }) else {
        return;
    };
    if inner.stopping.load(Ordering::Relaxed) {
        return; // dropped (released) here
    }
    let ld = Ordering::Relaxed;
    inner.width.store(w.max(0) as u32, ld);
    inner.height.store(h.max(0) as u32, ld);
    inner.kind.store(kind, ld);
    inner.frames.fetch_add(1, ld);
    let now = inner.started.elapsed().as_nanos().min((NONE - 1) as u128) as u64;
    inner.last_frame_ns.store(now, ld);
    inner.presenter.publish(buf);
}

impl SdrSession {
    /// Create the receiver and open the adapter on a helper thread, then
    /// apply `opts` and run `action`. Returns immediately.
    pub fn start(
        presenter: Arc<Presenter>,
        opts: SdrOptions,
        action: StartAction,
    ) -> Result<SdrSession, String> {
        // The last session may still be closing the adapter (on its reaper): this one opens it only after that.
        let closing = REAPER
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner)
            .take();
        presenter.clear();
        let taken_at_start = presenter.counters().taken;
        let inner = Arc::new(Inner {
            presenter,
            started: Instant::now(),
            frames: AtomicU64::new(0),
            last_frame_ns: AtomicU64::new(NONE),
            width: AtomicU32::new(0),
            height: AtomicU32::new(0),
            kind: AtomicI32::new(-1),
            stopping: AtomicBool::new(false),
        });
        let cb_user = Arc::into_raw(inner.clone());
        // SAFETY: callback + user stay valid until fpv_sdr_free (see Drop).
        let raw = unsafe { fpv_sdr_new(Some(on_frame), cb_user as *mut c_void) };
        let Some(raw) = NonNull::new(raw) else {
            // SAFETY: balances into_raw above; the bridge never saw it.
            unsafe { drop(Arc::from_raw(cb_user)) };
            return Err("Could not create the analog receiver.".into());
        };
        let raw = Arc::new(Mutex::new(Some(RawHandle(raw))));
        let phase = Arc::new(Mutex::new(Phase::Opening));
        let opener = {
            let raw = raw.clone();
            let phase = phase.clone();
            let inner = inner.clone();
            std::thread::Builder::new()
                .name("fpv-sdr-open".into())
                .spawn(move || {
                    if let Some(h) = closing {
                        let _ = h.join();
                    }
                    open_and_run(&raw, &phase, &inner, opts, action)
                })
                .map_err(|e| e.to_string())?
        };
        Ok(SdrSession {
            inner,
            cb_user,
            raw,
            phase,
            opener: Some(opener),
            rates: Mutex::new((
                RateWindow::new(Duration::from_secs(1)),
                RateWindow::new(Duration::from_secs(1)),
            )),
            taken_at_start,
            health: Mutex::new(Health::new()),
            keep_last: opts.keep_last_frame,
        })
    }

    fn with_ready(&self, f: impl FnOnce(*mut RawSdr)) -> Result<(), String> {
        if *self.phase.lock().unwrap() != Phase::Ready {
            return Err("The analog receiver is not ready yet.".into());
        }
        let g = self.raw.lock().unwrap();
        match g.as_ref() {
            Some(h) => {
                f(h.0.as_ptr());
                Ok(())
            }
            None => Err("The analog receiver is stopped.".into()),
        }
    }

    pub fn scan(&self, systems: ScanSystems) -> Result<(), String> {
        // SAFETY: valid handle under the lock.
        self.with_ready(|r| unsafe { fpv_sdr_scan(r, systems as i32, 0.0, 0) })?;
        self.new_picture_source();
        Ok(())
    }

    /// After a retune or scan the old pilot's picture must not be shown as
    /// "last frame" of the new one: drop it and restart the frame counters.
    fn new_picture_source(&self) {
        self.inner.frames.store(0, Ordering::Relaxed);
        self.inner.last_frame_ns.store(NONE, Ordering::Relaxed);
        self.inner.presenter.clear();
    }

    pub fn stop_scan(&self) -> Result<(), String> {
        self.with_ready(|r| unsafe { fpv_sdr_stop_scan(r) })
    }

    pub fn watch(&self, hz: f64, kind: VideoKind) -> Result<(), String> {
        if !(5.0e9..=6.1e9).contains(&hz) {
            return Err(format!("{:.0} MHz is outside the 5.8 GHz band.", hz / 1e6));
        }
        self.with_ready(|r| unsafe { fpv_sdr_watch(r, hz, kind as i32) })?;
        self.new_picture_source(); // a different pilot: drop the old picture
        Ok(())
    }

    pub fn idle(&self) -> Result<(), String> {
        self.with_ready(|r| unsafe { fpv_sdr_idle(r) })
    }

    pub fn set_comb(&self, on: bool) -> Result<(), String> {
        self.with_ready(|r| unsafe { fpv_sdr_set_comb(r, on as i32) })
    }

    pub fn set_diversity(&self, d: Diversity) -> Result<(), String> {
        self.with_ready(|r| unsafe { fpv_sdr_set_diversity(r, d as i32) })
    }

    pub fn set_hdz_format(&self, name: &str) -> Result<(), String> {
        let c = CString::new(name).map_err(|_| "bad format name".to_string())?;
        let mut rc = 0;
        self.with_ready(|r| rc = unsafe { fpv_sdr_set_hdz_format(r, c.as_ptr()) })?;
        if rc != 0 {
            return Err(format!("Unknown HDZero format \"{name}\"."));
        }
        Ok(())
    }

    /// Our state plus Kepyur's raw status (under "radio").
    pub fn status_json(&self) -> String {
        let phase = self.phase.lock().unwrap().clone();
        let radio = {
            let g = self.raw.lock().unwrap();
            match (&phase, g.as_ref()) {
                (Phase::Ready, Some(h)) => {
                    // SAFETY: valid handle under the lock; string freed below.
                    let p = unsafe { fpv_sdr_status_json(h.0.as_ptr()) };
                    if p.is_null() {
                        "null".to_string()
                    } else {
                        let s = unsafe { CStr::from_ptr(p) }.to_string_lossy().into_owned();
                        unsafe { fpv_sdr_string_free(p) };
                        s
                    }
                }
                _ => "null".to_string(),
            }
        };
        let phase = match phase {
            Phase::Ready if radio != "null" => {
                let lost = self
                    .health
                    .lock()
                    .unwrap()
                    .check(&radio, Instant::now(), || unsafe {
                        // SAFETY: plain libusb enumeration in the bridge, no handle involved.
                        fpv_sdr_adapter_present() != 0
                    });
                match lost {
                    Some(msg) => {
                        let mut p = self.phase.lock().unwrap();
                        if *p == Phase::Ready {
                            *p = Phase::Error(msg.into());
                        }
                        p.clone()
                    }
                    None => Phase::Ready,
                }
            }
            p => p,
        };
        let ld = Ordering::Relaxed;
        let elapsed = self.inner.started.elapsed();
        let last = self.inner.last_frame_ns.load(ld);
        let since_frame = (last != NONE).then(|| {
            elapsed
                .saturating_sub(Duration::from_nanos(last))
                .as_millis() as u64
        });
        let frames = self.inner.frames.load(ld);
        let pc = self.inner.presenter.counters();
        let shown = pc.taken.saturating_sub(self.taken_at_start);
        let (fps, shown_fps) = {
            let mut r = self.rates.lock().unwrap();
            (r.0.sample(elapsed, frames), r.1.sample(elapsed, shown))
        };
        let (phase_s, err) = match &phase {
            Phase::Opening => ("opening", None),
            Phase::Ready => ("ready", None),
            Phase::Error(e) => ("error", Some(e.clone())),
            Phase::Stopped => ("stopped", None),
        };
        let kind = match self.inner.kind.load(ld) {
            0 => "\"analog\"",
            1 => "\"hdz\"",
            _ => "null",
        };
        let w = self.inner.width.load(ld);
        let h = self.inner.height.load(ld);
        format!(
            "{{\"phase\":\"{phase_s}\",\"error\":{},\"frames\":{frames},\"fps\":{},\"ms_since_frame\":{},\"width\":{},\"height\":{},\"kind\":{kind},\"rendered\":{},\"rendered_fps\":{},\"keep_last_frame\":{},\"radio\":{radio}}}",
            err.map_or("null".into(), |e| json_str(&e)),
            fps.map_or("null".into(), |v| format!("{v:.2}")),
            since_frame.map_or("null".into(), |v| v.to_string()),
            if w > 0 { w.to_string() } else { "null".into() },
            if h > 0 { h.to_string() } else { "null".into() },
            shown,
            shown_fps.map_or("null".into(), |v| format!("{v:.2}")),
            self.keep_last,
        )
    }

    /// Stop decoding and release the adapter. Never blocks: a helper thread closes it (see `wait_closed`).
    pub fn stop(mut self) {
        self.shutdown();
    }

    fn shutdown(&mut self) {
        self.inner.stopping.store(true, Ordering::SeqCst);
        *self.phase.lock().unwrap() = Phase::Stopped;
        // Closing joins Kepyur's threads and talks to the chip; it can wait on an open (about 5 s) or on Kepyur's
        // own reopen of a jammed stream. Never on the caller's (UI) thread: a reaper does it. A new session's
        // opener waits for the reaper before it opens the adapter.
        let opener = self.opener.take();
        let raw = self.raw.clone();
        let cb_user = std::mem::replace(&mut self.cb_user, std::ptr::null()) as usize;
        let mut slot = REAPER
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        let previous = slot.take();
        *slot = Some(std::thread::spawn(move || {
            if let Some(p) = previous {
                let _ = p.join();
            }
            if let Some(h) = opener {
                let _ = h.join();
            }
            if let Some(h) = raw.lock().unwrap().take() {
                // SAFETY: last owner; joins Kepyur's threads, no callback after.
                unsafe { fpv_sdr_free(h.0.as_ptr()) };
            }
            if cb_user != 0 {
                // SAFETY: balances Arc::into_raw in start(); the bridge is gone.
                unsafe { drop(Arc::from_raw(cb_user as *const Inner)) };
            }
        }));
        drop(slot);
        self.inner.presenter.clear();
    }
}

impl Drop for SdrSession {
    fn drop(&mut self) {
        if *self.phase.lock().unwrap() != Phase::Stopped || !self.cb_user.is_null() {
            self.shutdown();
        }
    }
}

fn open_and_run(
    raw: &Mutex<Option<RawHandle>>,
    phase: &Mutex<Phase>,
    inner: &Inner,
    o: SdrOptions,
    action: StartAction,
) {
    let mut err = [0 as c_char; 256];
    let ptr = match raw.lock().unwrap().as_ref() {
        Some(h) => h.0.as_ptr(),
        None => return,
    };
    // SAFETY: the handle is only freed by shutdown() after this thread ends.
    let rc = unsafe { fpv_sdr_open(ptr, err.as_mut_ptr(), err.len()) };
    if inner.stopping.load(Ordering::SeqCst) {
        return;
    }
    if rc != 0 {
        let msg = unsafe { CStr::from_ptr(err.as_ptr()) }
            .to_string_lossy()
            .into_owned();
        *phase.lock().unwrap() = Phase::Error(friendly_open_error(&msg));
        return;
    }
    // At USB 2 the adapter streams at most 5 MS/s: analog needs 20, HDZero 40. Watching would only fault and
    // reopen in a loop, so close it and say what to do (as Kepyur's own app does).
    // SAFETY: open succeeded; the handle stays valid until shutdown() after this thread ends.
    if unsafe { fpv_sdr_is_usb3(ptr) } == 0 {
        unsafe { fpv_sdr_close(ptr) };
        *phase.lock().unwrap() = Phase::Error(ON_USB2.into());
        return;
    }
    unsafe {
        fpv_sdr_set_comb(ptr, o.comb as i32);
        fpv_sdr_set_diversity(ptr, o.diversity as i32);
        if let Ok(c) = CString::new(o.hdz_format) {
            fpv_sdr_set_hdz_format(ptr, c.as_ptr());
        }
        match action {
            StartAction::Scan(s) => fpv_sdr_scan(ptr, s as i32, 0.0, 0),
            StartAction::Watch { hz, kind } => fpv_sdr_watch(ptr, hz, kind as i32),
        }
    }
    let mut p = phase.lock().unwrap();
    if *p == Phase::Opening {
        *p = Phase::Ready;
    }
}

/// Kepyur's messages are technical; add what the user can do about it.
pub fn friendly_open_error(msg: &str) -> String {
    if msg.contains("not found") {
        "No supported USB Wi-Fi adapter found. Plug in a TP-Link Archer T4U v3 (or T3U / T3U Plus) and press Start again."
            .into()
    } else {
        format!("Could not open the USB adapter: {msg}")
    }
}

fn json_str(s: &str) -> String {
    let mut o = String::from("\"");
    for c in s.chars() {
        match c {
            '"' => o.push_str("\\\""),
            '\\' => o.push_str("\\\\"),
            '\n' => o.push_str("\\n"),
            c if (c as u32) < 0x20 => o.push_str(&format!("\\u{:04x}", c as u32)),
            c => o.push(c),
        }
    }
    o.push('"');
    o
}

#[cfg(test)]
mod tests {
    use super::*;

    fn radio(mode: &str, banks: u64) -> String {
        format!("{{\"open\":true,\"mode\":\"{mode}\",\"freq_hz\":5.917e+09,\"banks\":{banks},\"dropped\":0}}")
    }

    #[test]
    fn json_fields() {
        let r = radio("watch", 1234);
        assert_eq!(json_field_str(&r, "mode"), Some("watch"));
        assert_eq!(json_field_u64(&r, "banks"), Some(1234));
        assert_eq!(json_field_u64(&r, "missing"), None);
        assert_eq!(json_field_u64("{\"banks\":7}", "banks"), Some(7));
    }

    #[test]
    fn health_flags_an_unplugged_adapter() {
        let t0 = Instant::now();
        let mut h = Health::new();
        assert_eq!(
            h.check(&radio("watch", 10), t0, || panic!("not asked while moving")),
            None
        );
        let at = |ms| t0 + Duration::from_millis(ms);
        assert_eq!(
            h.check(&radio("watch", 10), at(1000), || panic!(
                "not asked before 1.5 s"
            )),
            None
        );
        assert_eq!(
            h.check(&radio("watch", 10), at(1600), || false),
            Some(UNPLUGGED)
        );
    }

    #[test]
    fn health_leaves_short_stalls_to_kepyur_and_gives_up_after_20_s() {
        let t0 = Instant::now();
        let at = |ms| t0 + Duration::from_millis(ms);
        let mut h = Health::new();
        h.check(&radio("scan", 5), t0, || true);
        let mut asked = 0;
        assert_eq!(
            h.check(&radio("scan", 5), at(1600), || {
                asked += 1;
                true
            }),
            None
        );
        assert_eq!(
            h.check(&radio("scan", 5), at(1900), || {
                asked += 1;
                true
            }),
            None
        );
        assert_eq!(asked, 1, "presence is asked at most once a second");
        // blocks moving again resets the clock
        assert_eq!(h.check(&radio("scan", 6), at(5000), || true), None);
        assert_eq!(h.check(&radio("scan", 6), at(24000), || true), None);
        assert_eq!(
            h.check(&radio("scan", 6), at(25100), || true),
            Some(STOPPED_RECEIVING)
        );
    }

    #[test]
    fn health_ignores_an_idle_radio() {
        let t0 = Instant::now();
        let mut h = Health::new();
        h.check(&radio("idle", 3), t0, || false);
        let later = t0 + Duration::from_secs(60);
        assert_eq!(h.check(&radio("idle", 3), later, || false), None);
    }

    #[test]
    fn friendly_errors() {
        assert!(friendly_open_error("adapter not found").contains("Archer T4U"));
        assert!(friendly_open_error("usb timeout").contains("usb timeout"));
    }

    /// Without an adapter the session must end in a readable error, and stop
    /// must be clean in every phase. (With an adapter attached this test
    /// would instead reach "ready"; it accepts both.)
    #[test]
    fn no_adapter_reports_error_and_stops_cleanly() {
        let p = Arc::new(Presenter::new());
        let s = SdrSession::start(
            p.clone(),
            SdrOptions::default(),
            StartAction::Scan(ScanSystems::Both),
        )
        .unwrap();
        let t0 = Instant::now();
        let mut last = String::new();
        while t0.elapsed() < Duration::from_secs(20) {
            last = s.status_json();
            if !last.contains("\"phase\":\"opening\"") {
                break;
            }
            std::thread::sleep(Duration::from_millis(50));
        }
        assert!(
            last.contains("\"phase\":\"error\"") || last.contains("\"phase\":\"ready\""),
            "{last}"
        );
        if last.contains("\"phase\":\"error\"") {
            assert!(last.contains("Archer T4U"), "{last}");
            assert!(s.watch(5.769e9, VideoKind::Analog).is_err());
        }
        s.stop();
        assert_eq!(p.counters().pending, 0);
    }

    #[test]
    fn stop_while_opening_does_not_block() {
        let p = Arc::new(Presenter::new());
        let s = SdrSession::start(
            p,
            SdrOptions::default(),
            StartAction::Scan(ScanSystems::Both),
        )
        .unwrap();
        let t0 = Instant::now();
        s.stop();
        assert!(
            t0.elapsed() < Duration::from_millis(500),
            "{:?}",
            t0.elapsed()
        );
    }

    #[test]
    fn rejects_out_of_band_watch() {
        let p = Arc::new(Presenter::new());
        let s = SdrSession::start(
            p,
            SdrOptions::default(),
            StartAction::Scan(ScanSystems::Both),
        )
        .unwrap();
        assert!(s
            .watch(2.4e9, VideoKind::Analog)
            .unwrap_err()
            .contains("outside"));
        s.stop();
    }
}
