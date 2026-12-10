// SPDX-License-Identifier: GPL-2.0-or-later
//! Analog / HDZero source control. One session, process-wide, independent of
//! the DJI session (both can run at once).

use std::sync::{Arc, Mutex, PoisonError};

use crate::sdr::{Diversity, ScanSystems, SdrOptions, SdrSession, StartAction, VideoKind};
use crate::{PRESENTERS, SOURCE_SDR};

static SESSION: Mutex<Option<SdrSession>> = Mutex::new(None);

fn diversity(d: i32) -> Diversity {
    match d {
        0 => Diversity::One,
        2 => Diversity::Best,
        _ => Diversity::Combine,
    }
}

fn kind(k: i32) -> VideoKind {
    if k == 1 {
        VideoKind::Hdz
    } else {
        VideoKind::Analog
    }
}

fn systems(s: i32) -> Result<ScanSystems, String> {
    match s {
        1 => Ok(ScanSystems::Analog),
        2 => Ok(ScanSystems::Hdz),
        3 => Ok(ScanSystems::Both),
        _ => Err(format!("Unknown scan scope {s}.")),
    }
}

/// Kepyur format names accepted from the UI.
pub fn hdz_format(name: &str) -> Result<&'static str, String> {
    match name.trim() {
        "" | "auto" => Ok("auto"),
        "legacy" => Ok("legacy"),
        "720p60" | "nano720" => Ok("720p60"),
        "540p90" => Ok("540p90"),
        "540p60" | "narrow540p60" => Ok("540p60"),
        other => Err(format!("Unknown HDZero format \"{other}\".")),
    }
}

pub fn start(
    watch_hz: f64,
    watch_kind: i32,
    div: i32,
    comb: bool,
    fmt: &str,
    keep_last: bool,
) -> Result<(), String> {
    let opts = SdrOptions {
        comb,
        diversity: diversity(div),
        hdz_format: hdz_format(fmt)?,
        keep_last_frame: keep_last,
    };
    let action = if watch_hz > 0.0 {
        if !(5.0e9..=6.1e9).contains(&watch_hz) {
            return Err(format!(
                "{:.0} MHz is outside the 5.8 GHz band.",
                watch_hz / 1e6
            ));
        }
        StartAction::Watch {
            hz: watch_hz,
            kind: kind(watch_kind),
        }
    } else {
        StartAction::Scan(ScanSystems::Both)
    };
    let mut g = SESSION.lock().unwrap_or_else(PoisonError::into_inner);
    if let Some(old) = g.take() {
        old.stop();
    }
    *g = Some(SdrSession::start(
        Arc::clone(&PRESENTERS[SOURCE_SDR]),
        opts,
        action,
    )?);
    Ok(())
}

pub fn stop() {
    let old = SESSION
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .take();
    if let Some(s) = old {
        s.stop();
    }
}

/// Stop, then wait up to `timeout` for the adapter to be closed (app exit). True if it was.
pub fn stop_and_wait(timeout: std::time::Duration) -> bool {
    stop();
    crate::sdr::wait_closed(timeout)
}

fn with<T>(f: impl FnOnce(&SdrSession) -> Result<T, String>) -> Result<T, String> {
    match SESSION
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .as_ref()
    {
        Some(s) => f(s),
        None => Err("The analog receiver is not started.".into()),
    }
}

pub fn scan(s: i32) -> Result<(), String> {
    let sys = systems(s)?;
    with(|x| x.scan(sys))
}

pub fn stop_scan() {
    let _ = with(|x| x.stop_scan());
}

pub fn watch(hz: f64, k: i32) -> Result<(), String> {
    with(|x| x.watch(hz, kind(k)))
}

pub fn configure(div: i32, comb: bool, fmt: &str) -> Result<(), String> {
    let f = hdz_format(fmt)?;
    with(|x| {
        x.set_diversity(diversity(div))?;
        x.set_comb(comb)?;
        x.set_hdz_format(f)
    })
}

pub fn status_json() -> String {
    match SESSION
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .as_ref()
    {
        Some(s) => s.status_json(),
        None => r#"{"phase":"off","error":null,"frames":0,"radio":null}"#.to_string(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn formats() {
        assert_eq!(hdz_format("").unwrap(), "auto");
        assert_eq!(hdz_format("nano720").unwrap(), "720p60");
        assert!(hdz_format("1080p").is_err());
    }

    #[test]
    fn not_started_errors() {
        assert!(
            scan(3).is_err()
                || SESSION
                    .lock()
                    .unwrap_or_else(PoisonError::into_inner)
                    .is_some()
        );
        assert!(systems(9).is_err());
        assert!(start(2.4e9, 0, 1, false, "auto", true)
            .unwrap_err()
            .contains("outside"));
    }
}
