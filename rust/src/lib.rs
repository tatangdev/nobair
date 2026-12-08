// SPDX-License-Identifier: GPL-2.0-or-later
//! FPV Spectator shared core: receiver sessions, network acquisition,
//! decode orchestration and diagnostics. Two sources at most, each with its
//! own presenter and platform texture:
//!
//!   DJI (SOURCE_DJI): UDP -> FFmpeg parser/decoder (VideoToolbox) -> Presenter
//!   SDR (SOURCE_SDR): USB adapter -> Kepyur radio (analog / HDZero) -> Presenter
//!
//! Hot path (no Dart involvement): Presenter -> platform texture.
//! Control path (Flutter bridge): start/stop, settings, status.

use std::sync::{Arc, LazyLock};

pub mod api;
pub mod config;
pub mod diagnostics;
pub mod ffi;
pub mod receivers;
#[cfg(feature = "sdr")]
pub mod sdr;
pub mod session;
pub mod video;

/// Source slots. One presenter (and one platform texture) per slot.
pub const SOURCE_DJI: usize = 0;
pub const SOURCE_SDR: usize = 1;
pub const SOURCE_COUNT: usize = 2;

/// The presentation mailboxes shared with the platform textures. They
/// outlive sessions so the registered Flutter textures stay valid.
pub static PRESENTERS: LazyLock<[Arc<video::presenter::Presenter>; SOURCE_COUNT]> =
    LazyLock::new(|| {
        [
            Arc::new(video::presenter::Presenter::new()),
            Arc::new(video::presenter::Presenter::new()),
        ]
    });
