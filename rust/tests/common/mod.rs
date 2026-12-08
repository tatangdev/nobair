#![allow(dead_code)]
// SPDX-License-Identifier: GPL-2.0-or-later
use std::net::UdpSocket;
use std::path::PathBuf;
use std::thread::sleep;
use std::time::{Duration, Instant};

use fpv_core::config::UdpReceiverConfig;
use fpv_core::diagnostics::ReceiverState;
use fpv_core::session::{Session, Snapshot};

pub fn fixture(name: &str) -> Vec<u8> {
    let p = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("tests/fixtures")
        .join(name);
    std::fs::read(&p).unwrap_or_else(|e| panic!("{}: {e}", p.display()))
}

pub fn free_port() -> u16 {
    UdpSocket::bind("127.0.0.1:0")
        .unwrap()
        .local_addr()
        .unwrap()
        .port()
}

pub fn local_config(port: u16) -> UdpReceiverConfig {
    UdpReceiverConfig {
        port,
        bind_address: Some("127.0.0.1".parse().unwrap()),
        // Most tests check that a lost signal releases the picture.
        keep_last_frame: false,
        ..Default::default()
    }
}

/// Send like Cosmostreamer: fixed-size blocks, paced.
pub fn send_stream(port: u16, data: &[u8], block: usize, per_block: Duration) {
    let s = UdpSocket::bind("127.0.0.1:0").unwrap();
    for chunk in data.chunks(block) {
        s.send_to(chunk, ("127.0.0.1", port)).unwrap();
        sleep(per_block);
    }
}

pub fn wait_for(
    session: &Session,
    timeout: Duration,
    pred: impl Fn(&Snapshot) -> bool,
) -> Snapshot {
    let t0 = Instant::now();
    loop {
        let s = session.snapshot();
        if pred(&s) {
            return s;
        }
        if t0.elapsed() > timeout {
            panic!("condition not reached within {timeout:?}; last snapshot: {s:#?}");
        }
        sleep(Duration::from_millis(10));
    }
}

pub fn is(state: ReceiverState) -> impl Fn(&Snapshot) -> bool {
    move |s| s.state == state
}
