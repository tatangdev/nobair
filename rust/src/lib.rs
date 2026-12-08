// SPDX-License-Identifier: GPL-2.0-or-later
//! FPV Spectator shared core: receiver sessions, network acquisition,
//! decode orchestration and diagnostics.
//!
//! Hot path (no Dart involvement):
//!   UDP -> FFmpeg parser/decoder (VideoToolbox) -> Presenter -> platform texture
//! Control path (Flutter bridge): start/stop, settings, status.

use std::sync::{Arc, LazyLock};

pub mod api;
pub mod config;
pub mod diagnostics;
pub mod ffi;
pub mod receivers;
pub mod session;
pub mod video;

/// The single presentation mailbox shared with the platform texture. It
/// outlives sessions so the registered Flutter texture stays valid.
pub static PRESENTER: LazyLock<Arc<video::presenter::Presenter>> =
    LazyLock::new(|| Arc::new(video::presenter::Presenter::new()));
