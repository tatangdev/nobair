// SPDX-License-Identifier: GPL-2.0-or-later
//! Hardware-independent session tests over localhost UDP with synthetic
//! fixtures. No Cosmostreamer, goggles or network access needed.

mod common;

use std::net::UdpSocket;
use std::sync::Arc;
use std::time::Duration;

use common::*;
use fpv_core::config::Timeouts;
use fpv_core::diagnostics::ReceiverState;
use fpv_core::session::Session;
use fpv_core::video::presenter::Presenter;

const BLOCK: usize = 1400;
const PACE: Duration = Duration::from_micros(300);

fn start(port: u16, presenter: &Arc<Presenter>) -> Session {
    Session::start(&local_config(port), Timeouts::default(), presenter.clone()).expect("start")
}

#[test]
fn bound_socket_is_waiting_not_connected() {
    let p = Arc::new(Presenter::new());
    let port = free_port();
    let s = start(port, &p);
    let snap = s.snapshot();
    assert_eq!(snap.state, ReceiverState::Waiting);
    assert_eq!(snap.datagrams, 0);
    assert_eq!(
        snap.hardware_decoding, None,
        "unknown until a picture is decoded"
    );
    s.stop();
}

#[test]
fn plays_fixture_and_presents_latest_frame() {
    let p = Arc::new(Presenter::new());
    let port = free_port();
    let s = start(port, &p);
    let data = fixture("testsrc_320x240_30fps.h264");
    send_stream(port, &data, BLOCK, PACE);
    let snap = wait_for(&s, Duration::from_secs(3), |s| s.decoded_frames >= 59);
    assert_eq!(snap.state, ReceiverState::Playing);
    assert_eq!((snap.width, snap.height), (Some(320), Some(240)));
    assert_eq!(snap.datagrams as usize, data.len().div_ceil(BLOCK));
    assert_eq!(snap.bytes as usize, data.len());
    assert_eq!(snap.decode_errors, 0);
    assert_eq!(snap.queue_overflow_datagrams, 0);
    assert!(snap.queue_depth <= snap.queue_capacity);
    // The parser emits an access unit when the next one starts, so the
    // final picture of a finished stream is held back: 59 of 60.
    assert_eq!(snap.access_units, 59);
    // Hosted CI runs macOS in a VM, which may not expose VideoToolbox
    // hardware decoding; it sets NOBAIR_CI_SOFTWARE_DECODE=1 and only
    // requires a decision either way. Real Macs must use hardware.
    #[cfg(target_os = "macos")]
    if std::env::var_os("NOBAIR_CI_SOFTWARE_DECODE").is_some() {
        assert!(snap.hardware_decoding.is_some(), "decode path reported");
    } else {
        assert_eq!(
            snap.hardware_decoding,
            Some(true),
            "VideoToolbox expected on macOS"
        );
    }
    // Only the newest picture is pending; older ones were dropped as stale.
    assert_eq!(snap.presenter_pending, 1);
    assert_eq!(snap.dropped_stale_frames, snap.decoded_frames - 1);
    let b = p.take().expect("latest frame");
    drop(b);
    assert!(p.take().is_none());
    s.stop();
}

#[test]
fn interruption_is_detected_and_recovers() {
    let p = Arc::new(Presenter::new());
    let port = free_port();
    let s = start(port, &p);
    let data = fixture("testsrc_320x240_30fps.h264");
    send_stream(port, &data, BLOCK, PACE);
    wait_for(&s, Duration::from_secs(3), is(ReceiverState::Playing));

    let lost = wait_for(&s, Duration::from_secs(3), is(ReceiverState::Interrupted));
    assert!(lost.ms_since_datagram.unwrap() > 500);
    // No stale picture may survive into the signal-loss period.
    wait_for(&s, Duration::from_secs(1), |s| s.presenter_pending == 0);
    assert!(p.take().is_none());

    let before = lost.decoded_frames;
    send_stream(port, &data, BLOCK, PACE);
    let back = wait_for(&s, Duration::from_secs(3), |s| {
        s.state == ReceiverState::Playing && s.decoded_frames >= before + 59
    });
    assert!(back.decoder_resets >= 1, "decoder reset on resume");
    s.stop();
}

#[test]
fn resolution_change_is_followed() {
    let p = Arc::new(Presenter::new());
    let port = free_port();
    let s = start(port, &p);
    send_stream(port, &fixture("testsrc_320x240_30fps.h264"), BLOCK, PACE);
    wait_for(&s, Duration::from_secs(3), |s| s.width == Some(320));
    send_stream(port, &fixture("testsrc_640x360_30fps.h264"), BLOCK, PACE);
    let snap = wait_for(&s, Duration::from_secs(3), |s| s.width == Some(640));
    assert_eq!(snap.height, Some(360));
    s.stop();
}

#[test]
fn garbage_input_does_not_fake_playback() {
    let p = Arc::new(Presenter::new());
    let port = free_port();
    let s = start(port, &p);
    // Deterministic pseudo-random bytes, no start codes guaranteed.
    let mut x: u32 = 0x1234_5678;
    let junk: Vec<u8> = (0..200_000)
        .map(|_| {
            x ^= x << 13;
            x ^= x >> 17;
            x ^= x << 5;
            (x >> 24) as u8
        })
        .collect();
    send_stream(port, &junk, BLOCK, Duration::from_micros(100));
    let snap = wait_for(&s, Duration::from_secs(2), |s| s.datagrams > 100);
    assert_eq!(snap.state, ReceiverState::Receiving, "data but no video");
    assert_eq!(snap.decoded_frames, 0);
    assert!(p.take().is_none());
    s.stop();
}

#[test]
fn corrupted_stream_recovers_at_next_keyframe() {
    let p = Arc::new(Presenter::new());
    let port = free_port();
    let s = start(port, &p);
    let clean = fixture("testsrc_320x240_30fps.h264");
    let mut data = clean.clone();
    // Drop a block in the first GOP (simulated packet loss).
    data.drain(20 * BLOCK..21 * BLOCK);
    // Keep the link live after the damaged part (the clean clip again, which
    // starts with an IDR), so "Playing" is judged while data still arrives.
    // Judging it after the stream ends races the 500 ms signal timeout on
    // slow machines (hosted CI decodes in software).
    let done = Arc::new(std::sync::atomic::AtomicBool::new(false));
    let sender = {
        let done = done.clone();
        std::thread::spawn(move || {
            send_stream(port, &data, BLOCK, PACE);
            while !done.load(std::sync::atomic::Ordering::Relaxed) {
                send_stream(port, &clean, BLOCK, PACE);
            }
        })
    };
    let snap = wait_for(&s, Duration::from_secs(10), |s| {
        s.access_units >= 55 && s.state == ReceiverState::Playing
    });
    done.store(true, std::sync::atomic::Ordering::Relaxed);
    sender.join().unwrap();
    // FFmpeg conceals within the GOP and is clean again after the next IDR.
    assert!(snap.decoded_frames >= 30, "{snap:#?}");
    assert_eq!(snap.state, ReceiverState::Playing);
    s.stop();
}

#[test]
fn stop_releases_port_and_pending_frame() {
    let p = Arc::new(Presenter::new());
    let port = free_port();
    let s = start(port, &p);
    send_stream(port, &fixture("testsrc_320x240_30fps.h264"), BLOCK, PACE);
    wait_for(&s, Duration::from_secs(3), |s| s.decoded_frames > 10);
    s.stop();
    assert_eq!(p.counters().pending, 0);
    UdpSocket::bind(("127.0.0.1", port)).expect("port released after stop");
}

#[test]
fn second_session_on_same_port_reports_conflict() {
    let p = Arc::new(Presenter::new());
    let port = free_port();
    let s = start(port, &p);
    let err = Session::start(&local_config(port), Timeouts::default(), p.clone())
        .err()
        .expect("conflict");
    assert!(err.contains("already in use"), "{err}");
    s.stop();
}

#[test]
fn source_filter_ignores_other_senders() {
    let p = Arc::new(Presenter::new());
    let port = free_port();
    let mut cfg = local_config(port);
    cfg.source_filter = Some("192.0.2.1".parse().unwrap()); // not us
    let s = Session::start(&cfg, Timeouts::default(), p.clone()).unwrap();
    send_stream(
        port,
        &fixture("testsrc_320x240_30fps.h264")[..20 * BLOCK],
        BLOCK,
        PACE,
    );
    let snap = wait_for(&s, Duration::from_secs(2), |s| s.filtered_datagrams >= 20);
    assert_eq!(snap.datagrams, 0);
    assert_eq!(snap.state, ReceiverState::Waiting);
    s.stop();
}

#[test]
fn repeated_start_stop_is_clean() {
    let p = Arc::new(Presenter::new());
    let port = free_port();
    for _ in 0..20 {
        let s = start(port, &p);
        s.stop();
    }
    UdpSocket::bind(("127.0.0.1", port)).expect("port free");
}

#[test]
fn keep_last_frame_holds_picture_through_signal_loss() {
    let p = Arc::new(Presenter::new());
    let port = free_port();
    let mut cfg = local_config(port);
    cfg.keep_last_frame = true;
    let s = Session::start(&cfg, Timeouts::default(), p.clone()).unwrap();
    send_stream(port, &fixture("testsrc_320x240_30fps.h264"), BLOCK, PACE);
    wait_for(&s, Duration::from_secs(3), is(ReceiverState::Playing));
    assert!(p.take_for_display().is_some());
    wait_for(&s, Duration::from_secs(3), is(ReceiverState::Interrupted));
    std::thread::sleep(Duration::from_millis(200));
    // State says interrupted (UI dims it), but the last picture is still there.
    assert!(p.take_for_display().is_some(), "last frame kept");
    s.stop();
    assert!(p.take_for_display().is_none(), "released on stop");
}
