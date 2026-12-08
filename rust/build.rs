// SPDX-License-Identifier: GPL-2.0-or-later
//! Compiles the C decoder shim and links FFmpeg (libavcodec, libavutil).
//!
//! FFmpeg location (build time only):
//!   1. FPV_FFMPEG_DIR  (expects include/ and lib/)
//!   2. Homebrew `ffmpeg` (development fallback, warns)
//!
//! The resulting binary references FFmpeg by the install names of those
//! libraries; see docs/architecture/packaging.md for bundling.
//!
//! No `cc` crate: on macOS this is two commands (clang, ar). Windows support
//! will revisit this (Phase 3).

use std::env;
use std::path::{Path, PathBuf};
use std::process::Command;

fn ffmpeg_dir() -> PathBuf {
    if let Ok(d) = env::var("FPV_FFMPEG_DIR") {
        return PathBuf::from(d);
    }
    for candidate in ["/opt/homebrew/opt/ffmpeg", "/usr/local/opt/ffmpeg"] {
        if Path::new(candidate)
            .join("include/libavcodec/avcodec.h")
            .exists()
        {
            println!(
                "cargo:warning=Using development FFmpeg at {candidate} (set FPV_FFMPEG_DIR to override). \
                 Binaries built this way depend on that installation at runtime."
            );
            return PathBuf::from(candidate);
        }
    }
    panic!("FFmpeg development files not found. Set FPV_FFMPEG_DIR to a directory with include/ and lib/.");
}

fn run(cmd: &mut Command) {
    let status = cmd
        .status()
        .unwrap_or_else(|e| panic!("failed to run {cmd:?}: {e}"));
    assert!(status.success(), "command failed: {cmd:?}");
}

fn main() {
    println!("cargo:rerun-if-changed=native/fpv_decoder.c");
    println!("cargo:rerun-if-changed=native/fpv_decoder.h");
    println!("cargo:rerun-if-env-changed=FPV_FFMPEG_DIR");

    let target_os = env::var("CARGO_CFG_TARGET_OS").unwrap();
    if target_os != "macos" {
        panic!("Only macOS is implemented in this phase (target_os = {target_os}).");
    }
    let arch = match env::var("CARGO_CFG_TARGET_ARCH").unwrap().as_str() {
        "aarch64" => "arm64",
        "x86_64" => "x86_64",
        other => panic!("unsupported arch {other}"),
    };
    let ff = ffmpeg_dir();
    let out = PathBuf::from(env::var("OUT_DIR").unwrap());
    let obj = out.join("fpv_decoder.o");
    let lib = out.join("libfpv_decoder.a");
    let opt = if env::var("PROFILE").as_deref() == Ok("release") {
        "-O2"
    } else {
        "-O1"
    };

    let mut cc = Command::new("xcrun");
    cc.args([
        "clang", "-c", opt, "-g", "-fPIC", "-Wall", "-Wextra", "-std=c11", "-arch", arch,
    ]);
    if let Ok(min) = env::var("MACOSX_DEPLOYMENT_TARGET") {
        cc.arg(format!("-mmacosx-version-min={min}"));
    }
    cc.arg("-I").arg(ff.join("include"));
    cc.arg("native/fpv_decoder.c").arg("-o").arg(&obj);
    run(&mut cc);
    let _ = std::fs::remove_file(&lib);
    run(Command::new("xcrun")
        .args(["ar", "rcs"])
        .arg(&lib)
        .arg(&obj));

    println!("cargo:rustc-link-search=native={}", out.display());
    println!("cargo:rustc-link-lib=static=fpv_decoder");
    println!(
        "cargo:rustc-link-search=native={}",
        ff.join("lib").display()
    );
    println!("cargo:rustc-link-lib=dylib=avcodec");
    println!("cargo:rustc-link-lib=dylib=avutil");
    println!("cargo:rustc-link-lib=framework=CoreVideo");
    println!("cargo:rustc-link-lib=framework=VideoToolbox");
    println!("cargo:rustc-link-lib=framework=CoreFoundation");

    if env::var("CARGO_FEATURE_SDR").is_ok() {
        build_sdr(&out);
    }
}

/// Analog / HDZero receiver: Kepyur (third_party/kepyur) + our bridge
/// (native/sdr), built with CMake + Ninja. Needs mipsel-linux-gnu binutils,
/// pkg-config and libusb (see docs/architecture/packaging.md).
fn build_sdr(out: &Path) {
    let manifest = PathBuf::from(env::var("CARGO_MANIFEST_DIR").unwrap());
    let src = manifest.join("../native/sdr");
    let kepyur = manifest.join("../third_party/kepyur");
    println!("cargo:rerun-if-changed={}", src.display());
    println!(
        "cargo:rerun-if-changed={}",
        kepyur.join("native/radio").display()
    );
    println!(
        "cargo:rerun-if-changed={}",
        kepyur.join("native/dsp").display()
    );
    // Xcode script phases and some shells lack Homebrew on PATH.
    let path = format!(
        "/opt/homebrew/bin:/usr/local/bin:{}",
        env::var("PATH").unwrap_or_default()
    );
    let build = out.join("sdr");
    run(Command::new("cmake")
        .env("PATH", &path)
        .arg("-S")
        .arg(&src)
        .arg("-B")
        .arg(&build)
        .args(["-G", "Ninja", "-DCMAKE_BUILD_TYPE=Release", "-Wno-dev"]));
    run(Command::new("cmake")
        .env("PATH", &path)
        .arg("--build")
        .arg(&build)
        .args(["--target", "fpv_sdr"]));
    let list = std::fs::read_to_string(build.join("link_libs.txt")).expect("link_libs.txt");
    for lib in list.lines().filter(|l| !l.trim().is_empty()) {
        let p = Path::new(lib.trim());
        let name = p.file_stem().unwrap().to_string_lossy();
        println!(
            "cargo:rustc-link-search=native={}",
            p.parent().unwrap().display()
        );
        println!(
            "cargo:rustc-link-lib=static={}",
            name.trim_start_matches("lib")
        );
    }
    let libs = Command::new("pkg-config")
        .env("PATH", &path)
        .args(["--libs-only-L", "libusb-1.0"])
        .output()
        .expect("pkg-config (brew install pkgconf)");
    for flag in String::from_utf8_lossy(&libs.stdout).split_whitespace() {
        if let Some(dir) = flag.strip_prefix("-L") {
            println!("cargo:rustc-link-search=native={dir}");
        }
    }
    println!("cargo:rustc-link-lib=dylib=usb-1.0");
    println!("cargo:rustc-link-lib=dylib=c++");
}
