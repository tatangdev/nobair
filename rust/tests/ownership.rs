// SPDX-License-Identifier: GPL-2.0-or-later
//! Reference ownership of platform buffers through the presenter.
#![cfg(target_os = "macos")]

use std::ffi::c_void;

use fpv_core::video::frame::PlatformBuffer;
use fpv_core::video::presenter::Presenter;

extern "C" {
    fn fpv_buffer_create_for_test(w: i32, h: i32) -> *mut c_void;
    fn fpv_buffer_retain_count(b: *mut c_void) -> std::ffi::c_long;
    fn fpv_buffer_release(b: *mut c_void);
}

fn new_buffer() -> (*mut c_void, PlatformBuffer) {
    unsafe {
        let raw = fpv_buffer_create_for_test(64, 64);
        assert!(!raw.is_null());
        // Keep an observer reference so we can read the count after drops.
        let observer = raw;
        fpv_core::video::frame::PlatformBuffer::from_retained(raw)
            .map(|b| {
                let c = b.clone(); // +1 for the observer
                std::mem::forget(c);
                (observer, b)
            })
            .unwrap()
    }
}

fn count(b: *mut c_void) -> i64 {
    unsafe { fpv_buffer_retain_count(b) as i64 }
}

#[test]
fn stale_frames_are_released_and_take_transfers_ownership() {
    let p = Presenter::new();
    let (o1, b1) = new_buffer();
    let (o2, b2) = new_buffer();
    assert_eq!(count(o1), 2);

    p.publish(b1);
    p.publish(b2); // b1 is stale: dropped and released
    assert_eq!(count(o1), 1, "stale frame released");
    assert_eq!(p.counters().dropped_stale, 1);

    let taken = p.take().unwrap().into_raw(); // ownership to "Flutter"
    assert_eq!(taken, o2);
    assert_eq!(count(o2), 2);
    unsafe { fpv_buffer_release(taken) }; // Flutter releases after rendering
    assert_eq!(count(o2), 1);

    unsafe {
        fpv_buffer_release(o1);
        fpv_buffer_release(o2);
    }
}

#[test]
fn clear_releases_pending() {
    let p = Presenter::new();
    let (o, b) = new_buffer();
    p.publish(b);
    assert_eq!(count(o), 2);
    p.clear();
    assert_eq!(count(o), 1);
    assert_eq!(p.counters().pending, 0);
    unsafe { fpv_buffer_release(o) };
}

#[test]
fn display_reissues_last_picture_until_cleared() {
    let p = Presenter::new();
    assert!(p.take_for_display().is_none(), "nothing shown yet");
    let (o, b) = new_buffer();
    p.publish(b);

    // First request gets the new picture; presenter keeps one reference.
    let first = p.take_for_display().unwrap().into_raw();
    assert_eq!(first, o);
    assert_eq!(count(o), 3); // observer + presenter.shown + caller
    unsafe { fpv_buffer_release(first) };

    // No newer picture: the same one again, never null (no blank frame).
    let again = p.take_for_display().unwrap().into_raw();
    assert_eq!(again, o);
    unsafe { fpv_buffer_release(again) };
    assert_eq!(
        p.counters().taken,
        1,
        "re-issue is not a new rendered frame"
    );
    assert_eq!(p.counters().reshown, 1);

    // A newer picture replaces the shown one, which is then released.
    let (o2, b2) = new_buffer();
    p.publish(b2);
    let newer = p.take_for_display().unwrap().into_raw();
    assert_eq!(newer, o2);
    unsafe { fpv_buffer_release(newer) };
    assert_eq!(count(o), 1, "previous shown picture released");

    // Signal loss / stop: nothing is shown any more.
    p.clear();
    assert!(p.take_for_display().is_none());
    assert_eq!(count(o2), 1);
    unsafe {
        fpv_buffer_release(o);
        fpv_buffer_release(o2);
    }
}

static NOTIFIED: std::sync::atomic::AtomicUsize = std::sync::atomic::AtomicUsize::new(0);
unsafe extern "C" fn count_notify(_user: *mut c_void) {
    NOTIFIED.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
}

/// Flutter caches the last image until told a frame changed, so clearing a
/// picture must notify too (otherwise the old picture stays on screen).
#[test]
fn clear_notifies_the_display() {
    use std::sync::atomic::Ordering::SeqCst;
    let p = Presenter::new();
    p.set_notify(Some(count_notify), std::ptr::null_mut());
    let (o, b) = new_buffer();
    p.publish(b);
    assert_eq!(NOTIFIED.load(SeqCst), 1);
    let shown = p.take_for_display().unwrap();
    drop(shown);
    p.clear();
    assert_eq!(
        NOTIFIED.load(SeqCst),
        2,
        "clear tells the display to re-ask"
    );
    assert!(
        p.take_for_display().is_none(),
        "and then there is nothing to show"
    );
    p.clear();
    assert_eq!(
        NOTIFIED.load(SeqCst),
        2,
        "clearing an empty presenter does not notify"
    );
    p.set_notify(None, std::ptr::null_mut());
    unsafe { fpv_buffer_release(o) };
}

/// `empty` counts display requests that got nothing (a blank display
/// frame); `reshown` counts requests answered with the previous picture.
/// Together they tell a black flash apart from a skipped picture.
#[test]
fn display_counters_separate_empty_from_reshown() {
    let p = Presenter::new();
    assert!(p.take_for_display().is_none());
    assert_eq!(p.counters().empty, 1, "nothing published yet");
    let (o, b) = new_buffer();
    p.publish(b);
    drop(p.take_for_display().unwrap());
    drop(p.take_for_display().unwrap());
    let c = p.counters();
    assert_eq!((c.taken, c.reshown, c.empty), (1, 1, 1));
    p.clear();
    unsafe { fpv_buffer_release(o) };
}
