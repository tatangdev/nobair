#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Builds the Rust core static library (rust/target/release/libfpv_core.a).
# Called by the Xcode "Build Rust core" phase and usable by hand.
# Xcode script phases do not inherit the login shell PATH, so look for cargo
# in the standard rustup location too.
set -eu
REPO_ROOT=$(cd "$(dirname "$0")/.." && pwd)
if ! command -v cargo >/dev/null 2>&1; then
  PATH="$HOME/.cargo/bin:$PATH"
fi
command -v cargo >/dev/null 2>&1 || { echo "error: cargo not found (install Rust via rustup)" >&2; exit 1; }
# Xcode exports variables that would otherwise leak into rustc/clang.
unset SDKROOT 2>/dev/null || true
# Homebrew build tools (cmake, ninja, pkg-config, mipsel binutils) for the SDR receiver.
PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
# NOBAIR_SDR=0 builds a digital-only core (DJI/Cosmostreamer): no Kepyur,
# no CMake/libusb/mipsel toolchain. Xcode passes it from RustCore.xcconfig.
FEATURES=""
if [ "${NOBAIR_SDR:-1}" = "0" ]; then
  FEATURES="--no-default-features"
  echo "note: building the Rust core without the analog / HDZero receiver (NOBAIR_SDR=0)"
fi
# shellcheck disable=SC2086 # FEATURES is intentionally word-split (empty or one flag)
exec cargo build --release $FEATURES --manifest-path "$REPO_ROOT/rust/Cargo.toml"
