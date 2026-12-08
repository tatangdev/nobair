// SPDX-License-Identifier: GPL-2.0-or-later
//! Decoder-side colour conversion (experimental, off by default): a BT.709
//! stream decoded to BGRA by VideoToolbox must keep BT.709 colours. Flutter's
//! own NV12 path would apply BT.601 instead (docs/architecture/
//! hardware-validation.md, "Colour").
#![cfg(target_os = "macos")]

mod common;

use std::ffi::c_void;

use common::fixture;
use fpv_core::video::decoder::{fourcc_name, H264Decoder};
use fpv_core::video::frame::PlatformBuffer;

extern "C" {
    fn fpv_buffer_read_bgra_for_test(b: *mut c_void, x: i32, y: i32, out: *mut u8) -> i32;
}

/// Decode the BT.709 SMPTE bars fixture; return the last picture and its info.
fn decode_bars(output_bgra: bool) -> (PlatformBuffer, i32, Option<String>) {
    let data = fixture("smptehdbars_640x360_bt709.h264");
    let mut dec = H264Decoder::with_output(true, output_bgra).expect("decoder");
    let mut last = None;
    for chunk in data.chunks(1400) {
        dec.push(chunk, |f| {
            last = Some((f.buffer, f.info.hardware, fourcc_name(f.info.pixel_format)))
        })
        .expect("push");
    }
    last.expect("at least one picture")
}

fn pixel(b: &PlatformBuffer, x: i32, y: i32) -> [u8; 4] {
    let raw = b.clone().into_raw();
    let mut out = [0u8; 4];
    // SAFETY: raw is a retained CVPixelBuffer; out has 4 bytes.
    let rc = unsafe { fpv_buffer_read_bgra_for_test(raw, x, y, out.as_mut_ptr()) };
    drop(unsafe { PlatformBuffer::from_retained(raw) });
    assert_eq!(rc, 0, "BGRA buffer expected");
    out
}

#[test]
fn default_output_stays_nv12() {
    let (_, hw, fmt) = decode_bars(false);
    if hw != 0 {
        assert_eq!(fmt.as_deref(), Some("420v"), "validated path unchanged");
    }
}

#[test]
fn bgra_output_keeps_bt709_colours() {
    let (buf, hw, fmt) = decode_bars(true);
    if hw == 0 {
        // Hosted CI VMs may lack VideoToolbox; the software fallback stays NV12.
        eprintln!("no hardware decoder here: BGRA conversion not exercised");
        return;
    }
    assert_eq!(fmt.as_deref(), Some("BGRA"));
    // SMPTE HD bars, top row, 75% bars. BGRA byte order.
    // Reference (FFmpeg swscale, 2026-12-08) for this fixture: BT.709 gives
    // red 173,0,1 / green 14,223,5 / blue 0,0,181; a BT.601 decode gives
    // 158,0,3 / 31,255,12 / 1,0,174.
    let (y, close) = (60, |v: u8, want: u8| v.abs_diff(want) <= 4);
    let [b, g, r, _] = pixel(&buf, 457, y); // red
    assert!(
        close(r, 173) && close(g, 0) && close(b, 1),
        "red bar: {r},{g},{b}"
    );
    let [b, g, r, _] = pixel(&buf, 320, y); // green
    assert!(
        close(r, 14) && close(g, 223) && close(b, 5),
        "green bar: {r},{g},{b}"
    );
    let [b, g, r, _] = pixel(&buf, 526, y); // blue
    assert!(
        close(r, 0) && close(g, 0) && close(b, 181),
        "blue bar: {r},{g},{b}"
    );
}
