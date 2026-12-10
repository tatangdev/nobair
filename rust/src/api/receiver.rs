// SPDX-License-Identifier: GPL-2.0-or-later
//! Receiver session control. One session at a time, process-wide.

use std::net::IpAddr;
use std::sync::{Arc, Mutex, PoisonError};

use crate::config::{Timeouts, UdpReceiverConfig};
use crate::diagnostics::ReceiverState;
use crate::session::{Session, Snapshot};
use crate::video::decoder;
use crate::{PRESENTERS, SOURCE_DJI};

static SESSION: Mutex<Option<Session>> = Mutex::new(None);

/// Settings coming from the UI. Strings are validated here so the UI gets a
/// readable message instead of a parse panic.
#[derive(Debug, Clone)]
pub struct ReceiverSettings {
    pub port: u16,
    /// Empty = all interfaces.
    pub bind_address: String,
    /// Empty = accept any sender.
    pub source_filter: String,
    pub prefer_hardware: bool,
    pub keep_last_frame: bool,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SessionState {
    Idle,
    Waiting,
    Receiving,
    Playing,
    Interrupted,
    Error,
}

impl From<ReceiverState> for SessionState {
    fn from(s: ReceiverState) -> Self {
        match s {
            ReceiverState::Idle => SessionState::Idle,
            ReceiverState::Waiting => SessionState::Waiting,
            ReceiverState::Receiving => SessionState::Receiving,
            ReceiverState::Playing => SessionState::Playing,
            ReceiverState::Interrupted => SessionState::Interrupted,
            ReceiverState::Error => SessionState::Error,
        }
    }
}

/// Throttled diagnostics for the UI (polled a few times per second).
#[derive(Debug, Clone)]
pub struct SessionStatus {
    pub state: SessionState,
    pub error: Option<String>,
    pub listen_address: Option<String>,
    pub backend: String,
    pub codec: Option<String>,
    pub width: Option<u32>,
    pub height: Option<u32>,
    pub hardware_decoding: Option<bool>,
    pub pixel_format: Option<String>,
    pub datagrams: u64,
    pub bytes: u64,
    pub filtered_datagrams: u64,
    pub bitrate_bps: Option<f64>,
    pub datagram_rate: Option<f64>,
    pub access_units: u64,
    pub decoded_frames: u64,
    pub decoded_fps: Option<f64>,
    pub rendered_frames: u64,
    pub rendered_fps: Option<f64>,
    pub dropped_stale_frames: u64,
    pub reshown_frames: u64,
    pub empty_display_frames: u64,
    pub corrupt_frames: u64,
    pub decode_errors: u64,
    pub parser_errors: u64,
    pub queue_depth: u64,
    pub queue_capacity: u64,
    pub queue_overflow_datagrams: u64,
    pub late_dropped_datagrams: u64,
    pub avg_decode_ms: Option<f64>,
    pub decoder_resets: u64,
    pub ms_since_datagram: Option<u64>,
    pub ms_since_frame: Option<u64>,
    pub uptime_ms: u64,
}

impl From<Snapshot> for SessionStatus {
    fn from(s: Snapshot) -> Self {
        SessionStatus {
            state: s.state.into(),
            error: s.error,
            listen_address: s.listen_address,
            backend: s.backend,
            codec: s.codec,
            width: s.width,
            height: s.height,
            hardware_decoding: s.hardware_decoding,
            pixel_format: s.pixel_format.clone(),
            datagrams: s.datagrams,
            bytes: s.bytes,
            filtered_datagrams: s.filtered_datagrams,
            bitrate_bps: s.bitrate_bps,
            datagram_rate: s.datagram_rate,
            access_units: s.access_units,
            decoded_frames: s.decoded_frames,
            decoded_fps: s.decoded_fps,
            rendered_frames: s.rendered_frames,
            rendered_fps: s.rendered_fps,
            dropped_stale_frames: s.dropped_stale_frames,
            reshown_frames: s.reshown_frames,
            empty_display_frames: s.empty_display_frames,
            corrupt_frames: s.corrupt_frames,
            decode_errors: s.decode_errors + s.unsupported_frames,
            parser_errors: s.parser_errors,
            queue_depth: s.queue_depth,
            queue_capacity: s.queue_capacity,
            queue_overflow_datagrams: s.queue_overflow_datagrams,
            late_dropped_datagrams: s.late_dropped_datagrams,
            avg_decode_ms: s.avg_decode_ms,
            decoder_resets: s.decoder_resets,
            ms_since_datagram: s.ms_since_datagram,
            ms_since_frame: s.ms_since_frame,
            uptime_ms: s.uptime_ms,
        }
    }
}

fn parse_ip(field: &str, value: &str) -> Result<Option<IpAddr>, String> {
    let v = value.trim();
    if v.is_empty() {
        return Ok(None);
    }
    v.parse::<IpAddr>()
        .map(Some)
        .map_err(|_| format!("{field} \"{v}\" is not a valid IP address."))
}

pub fn to_config(s: &ReceiverSettings) -> Result<UdpReceiverConfig, String> {
    let cfg = UdpReceiverConfig {
        port: s.port,
        bind_address: parse_ip("Bind address", &s.bind_address)?,
        source_filter: parse_ip("Source filter", &s.source_filter)?,
        prefer_hardware: s.prefer_hardware,
        keep_last_frame: s.keep_last_frame,
    };
    cfg.validate().map_err(|e| e.to_string())?;
    Ok(cfg)
}

/// Start receiving. Replaces any running session (stopping it first, so the
/// port is released before it is bound again).
pub fn start_receiver(settings: ReceiverSettings) -> Result<SessionStatus, String> {
    let cfg = to_config(&settings)?;
    let mut guard = SESSION.lock().unwrap_or_else(PoisonError::into_inner);
    if let Some(old) = guard.take() {
        old.stop();
    }
    let session = Session::start(
        &cfg,
        Timeouts::default(),
        Arc::clone(&PRESENTERS[SOURCE_DJI]),
    )?;
    let status = session.snapshot().into();
    *guard = Some(session);
    Ok(status)
}

/// Stop and release the socket, decoder and any pending picture.
pub fn stop_receiver() {
    let old = SESSION
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .take();
    if let Some(s) = old {
        s.stop();
    }
}

pub fn receiver_status() -> SessionStatus {
    match SESSION
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .as_ref()
    {
        Some(s) => s.snapshot().into(),
        None => Snapshot::idle(decoder::backend_version()).into(),
    }
}

pub fn default_port() -> u16 {
    crate::config::DEFAULT_PORT
}

#[cfg(test)]
mod tests {
    use super::*;

    fn settings() -> ReceiverSettings {
        ReceiverSettings {
            port: 3000,
            bind_address: String::new(),
            source_filter: String::new(),
            prefer_hardware: true,
            keep_last_frame: true,
        }
    }

    #[test]
    fn parses_settings() {
        let mut s = settings();
        s.bind_address = " 192.168.77.2 ".into();
        s.source_filter = "192.168.77.1".into();
        let c = to_config(&s).unwrap();
        assert_eq!(c.socket_addr().to_string(), "192.168.77.2:3000");
        assert_eq!(c.source_filter, Some("192.168.77.1".parse().unwrap()));
    }

    #[test]
    fn rejects_bad_ip_with_message() {
        let mut s = settings();
        s.source_filter = "cosmostreamer.local".into();
        let e = to_config(&s).unwrap_err();
        assert!(e.contains("Source filter"), "{e}");
    }

    #[test]
    fn rejects_port_zero() {
        let mut s = settings();
        s.port = 0;
        assert!(to_config(&s).is_err());
    }
}
