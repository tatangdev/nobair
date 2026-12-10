// SPDX-License-Identifier: GPL-2.0-or-later
//! Analog source control (Kepyur, built without HDZero). One session, process-wide, independent of
//! the DJI session (both can run at once).

use std::sync::{Arc, Mutex, PoisonError};

use crate::sdr::{Diversity, SdrOptions, SdrSession, StartAction};
use crate::{PRESENTERS, SOURCE_SDR};

static SESSION: Mutex<Option<SdrSession>> = Mutex::new(None);

fn diversity(d: i32) -> Diversity {
    match d {
        0 => Diversity::One,
        2 => Diversity::Best,
        _ => Diversity::Combine,
    }
}

pub fn start(watch_hz: f64, div: i32, comb: bool, keep_last: bool) -> Result<(), String> {
    let opts = SdrOptions {
        comb,
        diversity: diversity(div),
        keep_last_frame: keep_last,
    };
    let action = if watch_hz > 0.0 {
        if !(5.0e9..=6.1e9).contains(&watch_hz) {
            return Err(format!(
                "{:.0} MHz is outside the 5.8 GHz band.",
                watch_hz / 1e6
            ));
        }
        StartAction::Watch { hz: watch_hz }
    } else {
        StartAction::Scan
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

pub fn scan() -> Result<(), String> {
    with(|x| x.scan())
}

pub fn stop_scan() {
    let _ = with(|x| x.stop_scan());
}

pub fn watch(hz: f64) -> Result<(), String> {
    with(|x| x.watch(hz))
}

pub fn configure(div: i32, comb: bool) -> Result<(), String> {
    with(|x| {
        x.set_diversity(diversity(div))?;
        x.set_comb(comb)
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
    fn not_started_errors() {
        assert!(
            scan().is_err()
                || SESSION
                    .lock()
                    .unwrap_or_else(PoisonError::into_inner)
                    .is_some()
        );
        assert!(start(2.4e9, 1, false, true)
            .unwrap_err()
            .contains("outside"));
    }
}
