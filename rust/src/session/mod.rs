// SPDX-License-Identifier: GPL-2.0-or-later
//! One receiver session: a network thread and a decode thread.
//!
//! ```text
//! UDP socket --(datagrams, bounded queue)--> decode thread --> Presenter (latest frame)
//!  net thread                                 FFmpeg parser + VideoToolbox
//! ```
//!
//! The network thread never blocks on decoding, so the kernel socket buffer
//! is drained promptly. Every received datagram reaches the decoder unless
//! the bounded queue overflows (counted; the decoder then conceals or waits
//! for the next random-access point). Only presentation drops frames, and
//! only stale ones.

use std::net::SocketAddr;
use std::sync::atomic::{AtomicBool, AtomicU32, AtomicU64, AtomicUsize, Ordering};
use std::sync::mpsc::{sync_channel, Receiver, RecvTimeoutError, SyncSender, TrySendError};
use std::sync::{Arc, Mutex};
use std::thread::JoinHandle;
use std::time::{Duration, Instant};

use crate::config::{Timeouts, UdpReceiverConfig, MAX_DATAGRAM, MAX_QUEUE_AGE, QUEUE_CAPACITY};
use crate::diagnostics::{derive_state, RateWindow, ReceiverState};
use crate::receivers::udp;
use crate::video::decoder::{self, H264Decoder};
use crate::video::presenter::Presenter;

const NONE: u64 = u64::MAX;

/// Counters shared by the threads. Monotonic within a session.
#[derive(Default)]
struct Shared {
    stop: AtomicBool,
    datagrams: AtomicU64,
    bytes: AtomicU64,
    filtered: AtomicU64,
    queue_depth: AtomicUsize,
    queue_overflow: AtomicU64,
    /// Datagrams dropped because they waited longer than MAX_QUEUE_AGE (decoding fell behind).
    late_dropped: AtomicU64,
    access_units: AtomicU64,
    frames: AtomicU64,
    hardware_frames: AtomicU64,
    corrupt_frames: AtomicU64,
    decode_errors: AtomicU64,
    parser_errors: AtomicU64,
    unsupported: AtomicU64,
    decode_us_total: AtomicU64,
    decoder_resets: AtomicU64,
    width: AtomicU32,
    height: AtomicU32,
    /// 0 = unknown yet, 1 = software, 2 = hardware (from the last picture).
    hardware: AtomicU32,
    /// FourCC of the last picture's buffer (0 = none yet).
    pixel_format: AtomicU32,
    /// Nanoseconds since session start; NONE = never.
    last_datagram_ns: AtomicU64,
    last_frame_ns: AtomicU64,
    error: Mutex<Option<String>>,
    codec: Mutex<String>,
}

impl Shared {
    fn new() -> Self {
        let s = Self::default();
        s.last_datagram_ns.store(NONE, Ordering::Relaxed);
        s.last_frame_ns.store(NONE, Ordering::Relaxed);
        s
    }

    fn fail(&self, msg: String) {
        let mut e = self.error.lock().unwrap();
        if e.is_none() {
            *e = Some(msg);
        }
    }
}

/// Point-in-time diagnostics. Values a backend cannot measure are None.
#[derive(Debug, Clone, PartialEq)]
pub struct Snapshot {
    pub state: ReceiverState,
    pub error: Option<String>,
    pub listen_address: Option<String>,
    pub backend: String,
    pub codec: Option<String>,
    pub width: Option<u32>,
    pub height: Option<u32>,
    /// Some(true) only when the last picture came out of the hardware
    /// decoder as a GPU buffer (not merely because it was requested).
    pub hardware_decoding: Option<bool>,
    /// Pixel format of the last picture ("420v" NV12 video range, "BGRA").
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
    /// Display requests answered with the previous picture (nothing newer).
    pub reshown_frames: u64,
    /// Display requests answered with nothing while this session ran.
    pub empty_display_frames: u64,
    pub corrupt_frames: u64,
    pub decode_errors: u64,
    pub parser_errors: u64,
    pub unsupported_frames: u64,
    pub queue_depth: u64,
    pub queue_capacity: u64,
    pub queue_overflow_datagrams: u64,
    pub late_dropped_datagrams: u64,
    pub presenter_pending: u64,
    pub avg_decode_ms: Option<f64>,
    pub decoder_resets: u64,
    pub ms_since_datagram: Option<u64>,
    pub ms_since_frame: Option<u64>,
    pub uptime_ms: u64,
}

impl Snapshot {
    pub fn idle(backend: String) -> Self {
        Snapshot {
            state: ReceiverState::Idle,
            error: None,
            listen_address: None,
            backend,
            codec: None,
            width: None,
            height: None,
            hardware_decoding: None,
            pixel_format: None,
            datagrams: 0,
            bytes: 0,
            filtered_datagrams: 0,
            bitrate_bps: None,
            datagram_rate: None,
            access_units: 0,
            decoded_frames: 0,
            decoded_fps: None,
            rendered_frames: 0,
            rendered_fps: None,
            dropped_stale_frames: 0,
            reshown_frames: 0,
            empty_display_frames: 0,
            corrupt_frames: 0,
            decode_errors: 0,
            parser_errors: 0,
            unsupported_frames: 0,
            queue_depth: 0,
            queue_capacity: QUEUE_CAPACITY as u64,
            queue_overflow_datagrams: 0,
            late_dropped_datagrams: 0,
            presenter_pending: 0,
            avg_decode_ms: None,
            decoder_resets: 0,
            ms_since_datagram: None,
            ms_since_frame: None,
            uptime_ms: 0,
        }
    }
}

struct Rates {
    bytes: RateWindow,
    datagrams: RateWindow,
    frames: RateWindow,
    rendered: RateWindow,
}

pub struct Session {
    shared: Arc<Shared>,
    presenter: Arc<Presenter>,
    started: Instant,
    timeouts: Timeouts,
    listen: SocketAddr,
    taken_at_start: u64,
    dropped_at_start: u64,
    reshown_at_start: u64,
    empty_at_start: u64,
    threads: Vec<JoinHandle<()>>,
    rates: Mutex<Rates>,
}

impl Session {
    /// Bind the socket and start both threads. Bind and decoder-creation
    /// errors are returned synchronously so the UI can show them directly.
    pub fn start(
        config: &UdpReceiverConfig,
        timeouts: Timeouts,
        presenter: Arc<Presenter>,
    ) -> Result<Session, String> {
        config.validate().map_err(|e| e.to_string())?;
        decoder::set_backend_log_level(-8); // quiet; errors are counted instead
        let socket = udp::bind(config, timeouts.poll).map_err(|e| e.to_string())?;
        let listen = socket.local_addr().map_err(|e| e.to_string())?;
        let mut dec = H264Decoder::with_output(config.prefer_hardware, decoder::bgra_requested())?;

        presenter.clear();
        let c = presenter.counters();
        let shared = Arc::new(Shared::new());
        *shared.codec.lock().unwrap() = dec.codec_name();
        let started = Instant::now();
        let (tx, rx) = sync_channel::<(Vec<u8>, Instant)>(QUEUE_CAPACITY);

        let net = {
            let shared = shared.clone();
            let filter = config.source_filter;
            std::thread::Builder::new()
                .name("fpv-udp".into())
                .spawn(move || net_loop(socket, filter, tx, &shared, started))
                .map_err(|e| e.to_string())?
        };
        let keep_last = config.keep_last_frame;
        let dec_thread = {
            let shared = shared.clone();
            let presenter = presenter.clone();
            std::thread::Builder::new()
                .name("fpv-decode".into())
                .spawn(move || {
                    decode_loop(
                        &mut dec, rx, &shared, &presenter, started, timeouts, keep_last,
                    )
                })
                .map_err(|e| e.to_string())
        };
        let dec_thread = match dec_thread {
            Ok(t) => t,
            Err(e) => {
                // Don't leave the network thread holding the port.
                shared.stop.store(true, Ordering::SeqCst);
                let _ = net.join();
                return Err(e);
            }
        };

        let window = Duration::from_secs(1);
        Ok(Session {
            shared,
            presenter,
            started,
            timeouts,
            listen,
            taken_at_start: c.taken,
            dropped_at_start: c.dropped_stale,
            reshown_at_start: c.reshown,
            empty_at_start: c.empty,
            threads: vec![net, dec_thread],
            rates: Mutex::new(Rates {
                bytes: RateWindow::new(window),
                datagrams: RateWindow::new(window),
                frames: RateWindow::new(window),
                rendered: RateWindow::new(window),
            }),
        })
    }

    pub fn listen_address(&self) -> SocketAddr {
        self.listen
    }

    /// Stop both threads, wait for them, and release every native resource
    /// (socket, decoder, pending picture). Idempotent through Drop.
    pub fn stop(mut self) {
        self.shutdown();
    }

    fn shutdown(&mut self) {
        self.shared.stop.store(true, Ordering::SeqCst);
        for t in self.threads.drain(..) {
            let _ = t.join();
        }
        self.presenter.clear();
    }

    pub fn snapshot(&self) -> Snapshot {
        self.snapshot_at(Instant::now())
    }

    pub fn snapshot_at(&self, now: Instant) -> Snapshot {
        let s = &*self.shared;
        let ld = Ordering::Relaxed;
        let elapsed = now.saturating_duration_since(self.started);
        let since =
            |ns: u64| (ns != NONE).then(|| elapsed.saturating_sub(Duration::from_nanos(ns)));
        let since_datagram = since(s.last_datagram_ns.load(ld));
        let since_frame = since(s.last_frame_ns.load(ld));
        let error = s.error.lock().unwrap().clone();
        let state = derive_state(error.is_some(), since_datagram, since_frame, &self.timeouts);

        let pc = self.presenter.counters();
        let rendered = pc.taken.saturating_sub(self.taken_at_start);
        let frames = s.frames.load(ld);
        let bytes = s.bytes.load(ld);
        let datagrams = s.datagrams.load(ld);
        let mut r = self.rates.lock().unwrap();
        let bitrate = r.bytes.sample(elapsed, bytes).map(|v| v * 8.0);
        let dgram_rate = r.datagrams.sample(elapsed, datagrams);
        let fps = r.frames.sample(elapsed, frames);
        let rfps = r.rendered.sample(elapsed, rendered);
        drop(r);

        let w = s.width.load(ld);
        let h = s.height.load(ld);
        let decode_us = s.decode_us_total.load(ld);
        Snapshot {
            state,
            error,
            listen_address: Some(self.listen.to_string()),
            backend: decoder::backend_version(),
            codec: Some(s.codec.lock().unwrap().clone()),
            width: (w > 0).then_some(w),
            height: (h > 0).then_some(h),
            hardware_decoding: match s.hardware.load(ld) {
                1 => Some(false),
                2 => Some(true),
                _ => None,
            },
            pixel_format: decoder::fourcc_name(s.pixel_format.load(ld)),
            datagrams,
            bytes,
            filtered_datagrams: s.filtered.load(ld),
            bitrate_bps: if state == ReceiverState::Interrupted {
                Some(0.0)
            } else {
                bitrate
            },
            datagram_rate: dgram_rate,
            access_units: s.access_units.load(ld),
            decoded_frames: frames,
            decoded_fps: fps,
            rendered_frames: rendered,
            rendered_fps: rfps,
            dropped_stale_frames: pc.dropped_stale.saturating_sub(self.dropped_at_start),
            reshown_frames: pc.reshown.saturating_sub(self.reshown_at_start),
            empty_display_frames: pc.empty.saturating_sub(self.empty_at_start),
            corrupt_frames: s.corrupt_frames.load(ld),
            decode_errors: s.decode_errors.load(ld),
            parser_errors: s.parser_errors.load(ld),
            unsupported_frames: s.unsupported.load(ld),
            queue_depth: s.queue_depth.load(ld) as u64,
            queue_capacity: QUEUE_CAPACITY as u64,
            queue_overflow_datagrams: s.queue_overflow.load(ld),
            late_dropped_datagrams: s.late_dropped.load(ld),
            presenter_pending: pc.pending,
            avg_decode_ms: (frames > 0).then(|| decode_us as f64 / frames as f64 / 1000.0),
            decoder_resets: s.decoder_resets.load(ld),
            ms_since_datagram: since_datagram.map(|d| d.as_millis() as u64),
            ms_since_frame: since_frame.map(|d| d.as_millis() as u64),
            uptime_ms: elapsed.as_millis() as u64,
        }
    }
}

impl Drop for Session {
    fn drop(&mut self) {
        self.shutdown();
    }
}

fn nanos_since(started: Instant, at: Instant) -> u64 {
    at.saturating_duration_since(started)
        .as_nanos()
        .min((NONE - 1) as u128) as u64
}

fn net_loop(
    socket: std::net::UdpSocket,
    filter: Option<std::net::IpAddr>,
    tx: SyncSender<(Vec<u8>, Instant)>,
    s: &Shared,
    started: Instant,
) {
    let mut buf = vec![0u8; MAX_DATAGRAM];
    while !s.stop.load(Ordering::Relaxed) {
        match socket.recv_from(&mut buf) {
            Ok((n, src)) => {
                let now = Instant::now();
                if !udp::accepts(filter, &src) {
                    s.filtered.fetch_add(1, Ordering::Relaxed);
                    continue;
                }
                s.datagrams.fetch_add(1, Ordering::Relaxed);
                s.bytes.fetch_add(n as u64, Ordering::Relaxed);
                s.last_datagram_ns
                    .store(nanos_since(started, now), Ordering::Relaxed);
                if n == 0 {
                    continue;
                }
                s.queue_depth.fetch_add(1, Ordering::Relaxed);
                match tx.try_send((buf[..n].to_vec(), now)) {
                    Ok(()) => {}
                    Err(TrySendError::Full(_)) => {
                        s.queue_depth.fetch_sub(1, Ordering::Relaxed);
                        s.queue_overflow.fetch_add(1, Ordering::Relaxed);
                    }
                    Err(TrySendError::Disconnected(_)) => {
                        s.queue_depth.fetch_sub(1, Ordering::Relaxed);
                        break;
                    }
                }
            }
            Err(e)
                if matches!(
                    e.kind(),
                    std::io::ErrorKind::WouldBlock
                        | std::io::ErrorKind::TimedOut
                        | std::io::ErrorKind::Interrupted
                ) => {}
            Err(e) => {
                s.fail(format!("UDP receive failed: {e}"));
                break;
            }
        }
    }
    // socket and sender dropped here: decode thread sees Disconnected.
}

fn decode_loop(
    dec: &mut H264Decoder,
    rx: Receiver<(Vec<u8>, Instant)>,
    s: &Shared,
    presenter: &Presenter,
    started: Instant,
    t: Timeouts,
    keep_last: bool,
) {
    let mut last_arrival: Option<Instant> = None;
    let mut cleared_for_gap = false;
    loop {
        match rx.recv_timeout(t.poll) {
            Ok((data, arrived)) => {
                s.queue_depth.fetch_sub(1, Ordering::Relaxed);
                if s.stop.load(Ordering::Relaxed) {
                    break;
                }
                // Fallen behind: this datagram waited too long. Drop it and the rest of the backlog, and restart
                // at the next keyframe (as after an interruption) instead of showing ever older video.
                if arrived.elapsed() > MAX_QUEUE_AGE {
                    let mut dropped = 1u64;
                    while rx.try_recv().is_ok() {
                        s.queue_depth.fetch_sub(1, Ordering::Relaxed);
                        dropped += 1;
                    }
                    s.late_dropped.fetch_add(dropped, Ordering::Relaxed);
                    dec.reset();
                    s.decoder_resets.fetch_add(1, Ordering::Relaxed);
                    continue;
                }
                // Resume after an interruption: drop parser/reference state
                // so decoding restarts cleanly at the next random-access
                // point instead of predicting from pictures before the gap.
                if let Some(prev) = last_arrival {
                    if arrived.saturating_duration_since(prev) > t.signal {
                        dec.reset();
                        s.decoder_resets.fetch_add(1, Ordering::Relaxed);
                    }
                }
                last_arrival = Some(arrived);
                cleared_for_gap = false;
                let res = dec.push(&data, |f| {
                    let ld = Ordering::Relaxed;
                    s.width.store(f.info.width.max(0) as u32, ld);
                    s.height.store(f.info.height.max(0) as u32, ld);
                    s.hardware
                        .store(if f.info.hardware != 0 { 2 } else { 1 }, ld);
                    s.pixel_format.store(f.info.pixel_format, ld);
                    if f.info.hardware != 0 {
                        s.hardware_frames.fetch_add(1, ld);
                    }
                    if f.info.corrupt != 0 {
                        s.corrupt_frames.fetch_add(1, ld);
                    }
                    s.decode_us_total
                        .fetch_add(f.info.decode_us.max(0) as u64, ld);
                    s.frames.fetch_add(1, ld);
                    s.last_frame_ns
                        .store(nanos_since(started, Instant::now()), ld);
                    presenter.publish(f.buffer);
                });
                match res {
                    Ok(st) => {
                        let ld = Ordering::Relaxed;
                        s.access_units.fetch_add(st.access_units as u64, ld);
                        s.decode_errors.fetch_add(st.decode_errors as u64, ld);
                        s.unsupported.fetch_add(st.dropped_unsupported as u64, ld);
                    }
                    Err(_) => {
                        s.parser_errors.fetch_add(1, Ordering::Relaxed);
                        dec.reset();
                        s.decoder_resets.fetch_add(1, Ordering::Relaxed);
                    }
                }
            }
            Err(RecvTimeoutError::Timeout) => {
                if s.stop.load(Ordering::Relaxed) {
                    break;
                }
                // Signal lost: release the old picture unless the user wants
                // the last frame kept (the UI then dims it, never as live).
                if let Some(prev) = last_arrival {
                    if !cleared_for_gap && prev.elapsed() > t.signal {
                        if !keep_last {
                            presenter.clear();
                        }
                        cleared_for_gap = true;
                    }
                }
            }
            Err(RecvTimeoutError::Disconnected) => break,
        }
    }
    // Drain so queue_depth returns to zero; data is discarded on stop.
    while rx.try_recv().is_ok() {
        s.queue_depth.fetch_sub(1, Ordering::Relaxed);
    }
}
