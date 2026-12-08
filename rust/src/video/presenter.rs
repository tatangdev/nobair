//! Latest-frame mailbox between the decode thread and the platform texture.
//!
//! The decoder must see every compressed access unit (reference state), but
//! presentation only ever wants the newest picture. A single slot gives
//! that: publishing over an unconsumed picture drops the stale one and
//! counts it. Queue depth is therefore 0 or 1 by construction.

use std::ffi::c_void;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::Mutex;

use super::frame::PlatformBuffer;

/// Called (from the decode thread) after a new picture is published, so the
/// platform layer can tell Flutter that the texture changed.
pub type FrameAvailableFn = unsafe extern "C" fn(user: *mut c_void);

struct Notify {
    cb: FrameAvailableFn,
    user: *mut c_void,
}
// The platform registers a thread-safe callback and keeps `user` alive
// until it unregisters.
unsafe impl Send for Notify {}

pub struct Presenter {
    slot: Mutex<Option<PlatformBuffer>>,
    notify: Mutex<Option<Notify>>,
    published: AtomicU64,
    taken: AtomicU64,
    dropped_stale: AtomicU64,
}

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct PresenterCounters {
    pub published: u64,
    pub taken: u64,
    pub dropped_stale: u64,
    pub pending: u64,
}

impl Presenter {
    pub const fn new() -> Self {
        Self {
            slot: Mutex::new(None),
            notify: Mutex::new(None),
            published: AtomicU64::new(0),
            taken: AtomicU64::new(0),
            dropped_stale: AtomicU64::new(0),
        }
    }

    pub fn publish(&self, buffer: PlatformBuffer) {
        let old = self.slot.lock().unwrap().replace(buffer);
        self.published.fetch_add(1, Ordering::Relaxed);
        if old.is_some() {
            self.dropped_stale.fetch_add(1, Ordering::Relaxed);
        }
        drop(old); // release outside the lock
        if let Some(n) = self.notify.lock().unwrap().as_ref() {
            // SAFETY: registered by the platform, valid until unregistered.
            unsafe { (n.cb)(n.user) }
        }
    }

    /// Take the newest picture, if any (ownership to the caller).
    pub fn take(&self) -> Option<PlatformBuffer> {
        let b = self.slot.lock().unwrap().take();
        if b.is_some() {
            self.taken.fetch_add(1, Ordering::Relaxed);
        }
        b
    }

    /// Drop any pending picture so a stale frame is never shown later.
    pub fn clear(&self) {
        let old = self.slot.lock().unwrap().take();
        drop(old);
    }

    pub fn set_notify(&self, cb: Option<FrameAvailableFn>, user: *mut c_void) {
        *self.notify.lock().unwrap() = cb.map(|cb| Notify { cb, user });
    }

    pub fn counters(&self) -> PresenterCounters {
        PresenterCounters {
            published: self.published.load(Ordering::Relaxed),
            taken: self.taken.load(Ordering::Relaxed),
            dropped_stale: self.dropped_stale.load(Ordering::Relaxed),
            pending: self.slot.lock().unwrap().is_some() as u64,
        }
    }
}

impl Default for Presenter {
    fn default() -> Self {
        Self::new()
    }
}
