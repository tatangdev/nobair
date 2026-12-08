// SPDX-License-Identifier: GPL-2.0-or-later
//! Raw UDP H.264 socket. Connectionless: a bound socket proves nothing
//! about a sender; state comes from observed datagrams.

use std::io;
use std::net::{IpAddr, SocketAddr, UdpSocket};
use std::time::Duration;

use crate::config::UdpReceiverConfig;

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum BindError {
    PortInUse { port: u16 },
    AddressNotAvailable { addr: SocketAddr },
    PermissionDenied { addr: SocketAddr },
    Other { addr: SocketAddr, message: String },
}

impl std::fmt::Display for BindError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            BindError::PortInUse { port } => write!(
                f,
                "UDP port {port} is already in use by another program (for example ffplay). \
                 Close it or choose another port."
            ),
            BindError::AddressNotAvailable { addr } => write!(
                f,
                "Cannot listen on {addr}: that address is not assigned to this computer. \
                 Check the Ethernet adapter or clear the bind address."
            ),
            BindError::PermissionDenied { addr } => {
                write!(f, "Permission denied when listening on {addr}.")
            }
            BindError::Other { addr, message } => write!(f, "Cannot listen on {addr}: {message}"),
        }
    }
}

pub fn classify(addr: SocketAddr, e: &io::Error) -> BindError {
    match e.kind() {
        io::ErrorKind::AddrInUse => BindError::PortInUse { port: addr.port() },
        io::ErrorKind::AddrNotAvailable => BindError::AddressNotAvailable { addr },
        io::ErrorKind::PermissionDenied => BindError::PermissionDenied { addr },
        _ => BindError::Other {
            addr,
            message: e.to_string(),
        },
    }
}

/// Bind without address/port reuse so a conflict is reported, not shared.
pub fn bind(config: &UdpReceiverConfig, poll: Duration) -> Result<UdpSocket, BindError> {
    let addr = config.socket_addr();
    let sock = UdpSocket::bind(addr).map_err(|e| classify(addr, &e))?;
    sock.set_read_timeout(Some(poll))
        .map_err(|e| classify(addr, &e))?;
    Ok(sock)
}

/// True if a datagram from `src` passes the optional source filter.
pub fn accepts(filter: Option<IpAddr>, src: &SocketAddr) -> bool {
    match filter {
        None => true,
        Some(ip) => src.ip() == ip,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn port_conflict_is_reported() {
        let first = UdpSocket::bind("127.0.0.1:0").unwrap();
        let port = first.local_addr().unwrap().port();
        let cfg = UdpReceiverConfig {
            port,
            bind_address: Some("127.0.0.1".parse().unwrap()),
            ..Default::default()
        };
        let err = bind(&cfg, Duration::from_millis(10)).unwrap_err();
        assert_eq!(err, BindError::PortInUse { port });
        assert!(err.to_string().contains("already in use"));
    }

    #[test]
    fn foreign_bind_address_is_reported() {
        // TEST-NET-1 is never assigned to a local interface.
        let cfg = UdpReceiverConfig {
            port: 3000,
            bind_address: Some("192.0.2.123".parse().unwrap()),
            ..Default::default()
        };
        let err = bind(&cfg, Duration::from_millis(10)).unwrap_err();
        assert!(
            matches!(err, BindError::AddressNotAvailable { .. }),
            "{err:?}"
        );
    }

    #[test]
    fn source_filter() {
        let a: SocketAddr = "192.168.77.1:4000".parse().unwrap();
        assert!(accepts(None, &a));
        assert!(accepts(Some("192.168.77.1".parse().unwrap()), &a));
        assert!(!accepts(Some("192.168.77.9".parse().unwrap()), &a));
    }
}
