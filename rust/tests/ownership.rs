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
