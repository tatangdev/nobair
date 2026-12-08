// SPDX-License-Identifier: GPL-2.0-or-later
//! Owned reference to a platform video buffer.
//!
//! macOS: an IOSurface-backed `CVPixelBufferRef` (NV12) produced by
//! VideoToolbox or by the software-fallback copy. The pixels never cross
//! into Rust or Dart; only the reference is moved.

use std::ffi::c_void;
use std::ptr::NonNull;

extern "C" {
    fn fpv_buffer_retain(buffer: *mut c_void);
    fn fpv_buffer_release(buffer: *mut c_void);
}

/// Holds exactly one retain on the underlying buffer; releases it on drop.
pub struct PlatformBuffer(NonNull<c_void>);

// CoreVideo buffers are reference counted thread-safely.
unsafe impl Send for PlatformBuffer {}

impl PlatformBuffer {
    /// Adopt a +1 retained reference. Returns None for null.
    ///
    /// # Safety
    /// `ptr` must be null or a retained platform buffer that the caller
    /// transfers ownership of.
    pub unsafe fn from_retained(ptr: *mut c_void) -> Option<Self> {
        NonNull::new(ptr).map(Self)
    }

    /// Give the +1 reference to the caller (e.g. Flutter's copyPixelBuffer,
    /// which releases it after rendering).
    pub fn into_raw(self) -> *mut c_void {
        let p = self.0.as_ptr();
        std::mem::forget(self);
        p
    }
}

impl Clone for PlatformBuffer {
    fn clone(&self) -> Self {
        // SAFETY: self holds a valid reference.
        unsafe { fpv_buffer_retain(self.0.as_ptr()) };
        Self(self.0)
    }
}

impl Drop for PlatformBuffer {
    fn drop(&mut self) {
        // SAFETY: we own one reference.
        unsafe { fpv_buffer_release(self.0.as_ptr()) }
    }
}
