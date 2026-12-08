// SPDX-License-Identifier: GPL-2.0-or-later
//! Control-plane API exposed to Flutter. Carries commands, configuration,
//! state and diagnostics only; video pixels never pass through here.
pub mod receiver;
#[cfg(feature = "sdr")]
pub mod sdr;
