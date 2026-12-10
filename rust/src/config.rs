// SPDX-License-Identifier: GPL-2.0-or-later
//! Receiver configuration and validation.

use std::net::{IpAddr, Ipv4Addr, SocketAddr};
use std::time::Duration;

pub const DEFAULT_PORT: u16 = 3000;

/// User-facing receiver settings for the raw UDP H.264 source.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct UdpReceiverConfig {
    /// Local UDP port to listen on.
    pub port: u16,
    /// Local address to bind; None = all IPv4 interfaces (0.0.0.0).
    pub bind_address: Option<IpAddr>,
    /// Accept datagrams only from this sender; None = any sender.
    pub source_filter: Option<IpAddr>,
    /// Request VideoToolbox (or the platform hardware decoder).
    pub prefer_hardware: bool,
    /// On signal loss keep the last picture available to the display (the UI
    /// dims it and labels it as not live) instead of releasing it.
    pub keep_last_frame: bool,
}

impl Default for UdpReceiverConfig {
    fn default() -> Self {
        Self {
            port: DEFAULT_PORT,
            bind_address: None,
            source_filter: None,
            prefer_hardware: true,
            keep_last_frame: true,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ConfigError {
    PortZero,
    AddressFamilyMismatch,
}

impl std::fmt::Display for ConfigError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            ConfigError::PortZero => write!(f, "Port must be between 1 and 65535."),
            ConfigError::AddressFamilyMismatch => {
                write!(
                    f,
                    "Bind address and source filter must both be IPv4 or both be IPv6."
                )
            }
        }
    }
}

impl UdpReceiverConfig {
    pub fn validate(&self) -> Result<(), ConfigError> {
        if self.port == 0 {
            return Err(ConfigError::PortZero);
        }
        if let (Some(b), Some(s)) = (self.bind_address, self.source_filter) {
            if b.is_ipv4() != s.is_ipv4() && !b.is_unspecified() {
                return Err(ConfigError::AddressFamilyMismatch);
            }
        }
        Ok(())
    }

    pub fn socket_addr(&self) -> SocketAddr {
        SocketAddr::new(
            self.bind_address
                .unwrap_or(IpAddr::V4(Ipv4Addr::UNSPECIFIED)),
            self.port,
        )
    }
}

/// Session timing. Not user-facing; tests shorten these.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Timeouts {
    /// No datagram for this long after data was flowing = signal interrupted.
    pub signal: Duration,
    /// Data flowing but no decoded picture for this long = not playing.
    pub frame: Duration,
    /// Socket read timeout; bounds how fast stop() is observed.
    pub poll: Duration,
}

impl Default for Timeouts {
    fn default() -> Self {
        Self {
            signal: Duration::from_millis(500),
            // No new picture for 250 ms (about 15 frames at 60 fps) is no longer "playing": a frozen picture
            // must not stay live for long. The tile then keeps it dimmed.
            frame: Duration::from_millis(250),
            poll: Duration::from_millis(50),
        }
    }
}

/// Bound on datagrams waiting between the network and decode threads. Cosmostreamer sends about 125 datagrams a
/// second of about 7.6 KB each (measured 2026-12-08), so this is about 16 s of video: a memory bound only. The
/// latency bound is [`MAX_QUEUE_AGE`].
pub const QUEUE_CAPACITY: usize = 2048;
/// A datagram that waited longer than this in the queue means decoding has fallen behind: the backlog is dropped
/// and decoding restarts at the next keyframe, rather than showing ever older video.
pub const MAX_QUEUE_AGE: Duration = Duration::from_millis(300);
/// Largest UDP payload we accept.
pub const MAX_DATAGRAM: usize = 65_536;

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn default_listens_on_3000_all_interfaces() {
        let c = UdpReceiverConfig::default();
        assert_eq!(c.port, 3000);
        assert_eq!(c.socket_addr().to_string(), "0.0.0.0:3000");
        assert!(c.validate().is_ok());
    }

    #[test]
    fn rejects_port_zero() {
        let c = UdpReceiverConfig {
            port: 0,
            ..Default::default()
        };
        assert_eq!(c.validate(), Err(ConfigError::PortZero));
    }

    #[test]
    fn rejects_mixed_families() {
        let c = UdpReceiverConfig {
            bind_address: Some("192.168.77.2".parse().unwrap()),
            source_filter: Some("::1".parse().unwrap()),
            ..Default::default()
        };
        assert_eq!(c.validate(), Err(ConfigError::AddressFamilyMismatch));
    }

    #[test]
    fn custom_bind_address() {
        let c = UdpReceiverConfig {
            port: 5600,
            bind_address: Some("127.0.0.1".parse().unwrap()),
            ..Default::default()
        };
        assert_eq!(c.socket_addr().to_string(), "127.0.0.1:5600");
    }
}
