// SPDX-License-Identifier: GPL-2.0-or-later
//! Rolling-window rates and receiver state derivation. Pure and testable.

use std::collections::VecDeque;
use std::time::Duration;

use crate::config::Timeouts;

/// Receiver state as shown to the user. A bound socket alone is `Waiting`,
/// never "connected": raw UDP has no connection.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ReceiverState {
    /// No session.
    Idle,
    /// Socket bound, no datagram seen yet.
    Waiting,
    /// Datagrams arriving, but no picture decoded recently.
    Receiving,
    /// Pictures decoded recently and data still arriving.
    Playing,
    /// Data was flowing and stopped (signal loss).
    Interrupted,
    /// Session failed; see the error message.
    Error,
}

/// `since_*` are the time elapsed since the last datagram / decoded picture,
/// or None if none has happened in this session.
pub fn derive_state(
    error: bool,
    since_datagram: Option<Duration>,
    since_frame: Option<Duration>,
    t: &Timeouts,
) -> ReceiverState {
    if error {
        return ReceiverState::Error;
    }
    match since_datagram {
        None => ReceiverState::Waiting,
        Some(d) if d > t.signal => ReceiverState::Interrupted,
        Some(_) => match since_frame {
            Some(f) if f <= t.frame => ReceiverState::Playing,
            _ => ReceiverState::Receiving,
        },
    }
}

/// Rate of a monotonically increasing counter over a trailing window.
/// Fed by the (throttled) snapshot poller, not per packet.
#[derive(Debug, Clone)]
pub struct RateWindow {
    window: Duration,
    samples: VecDeque<(Duration, u64)>,
}

impl RateWindow {
    pub fn new(window: Duration) -> Self {
        Self {
            window,
            samples: VecDeque::new(),
        }
    }

    /// Record `value` at monotonic time `at`; return per-second rate over the
    /// span covered (None until two samples span at least 1/4 of the window).
    pub fn sample(&mut self, at: Duration, value: u64) -> Option<f64> {
        if let Some(&(_, last)) = self.samples.back() {
            if value < last {
                self.samples.clear(); // counter reset (new session)
            }
        }
        self.samples.push_back((at, value));
        while self.samples.len() > 2 {
            let (t1, _) = self.samples[1];
            if at.saturating_sub(t1) >= self.window {
                self.samples.pop_front();
            } else {
                break;
            }
        }
        let (t0, v0) = *self.samples.front()?;
        let span = at.saturating_sub(t0);
        if span < self.window / 4 || span.is_zero() {
            return None;
        }
        Some((value - v0) as f64 / span.as_secs_f64())
    }

    pub fn reset(&mut self) {
        self.samples.clear();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn ms(v: u64) -> Duration {
        Duration::from_millis(v)
    }

    #[test]
    fn states() {
        let t = Timeouts::default();
        assert_eq!(derive_state(false, None, None, &t), ReceiverState::Waiting);
        assert_eq!(
            derive_state(false, Some(ms(10)), None, &t),
            ReceiverState::Receiving
        );
        assert_eq!(
            derive_state(false, Some(ms(10)), Some(ms(20)), &t),
            ReceiverState::Playing
        );
        assert_eq!(
            derive_state(false, Some(ms(10)), Some(ms(900)), &t),
            ReceiverState::Receiving
        );
        assert_eq!(
            derive_state(false, Some(ms(900)), Some(ms(900)), &t),
            ReceiverState::Interrupted
        );
        assert_eq!(
            derive_state(false, Some(ms(900)), None, &t),
            ReceiverState::Interrupted
        );
        assert_eq!(
            derive_state(true, Some(ms(1)), Some(ms(1)), &t),
            ReceiverState::Error
        );
    }

    #[test]
    fn rate_over_window() {
        let mut r = RateWindow::new(ms(1000));
        assert_eq!(r.sample(ms(0), 0), None);
        assert_eq!(r.sample(ms(100), 10), None); // span too short
        let v = r.sample(ms(500), 50).unwrap();
        assert!((v - 100.0).abs() < 1e-9);
        // old samples age out; rate follows the recent slope
        r.sample(ms(1500), 150);
        let v = r.sample(ms(2500), 1150).unwrap();
        assert!((v - 1000.0).abs() < 1e-6, "{v}");
    }

    #[test]
    fn rate_resets_when_counter_goes_back() {
        let mut r = RateWindow::new(ms(1000));
        r.sample(ms(0), 100);
        r.sample(ms(500), 200);
        assert_eq!(r.sample(ms(600), 5), None);
    }
}
