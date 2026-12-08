#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Passive, read-only snapshot of macOS USB + network state for the Phase 1 bench log.
# Usage: scripts/capture_usb_state.sh LABEL [SESSION_DIR]
#   LABEL        e.g. 0-baseline, 1-usbc-usbc, 2-usba-adapter
#   SESSION_DIR  defaults to the path stored in captures/CURRENT
# Writes only under the gitignored captures/ directory. No USB writes, no sudo.
set -eu
cd "$(dirname "$0")/.."
LABEL=${1:?label required}
S=${2:-$(cat captures/CURRENT 2>/dev/null || true)}
[ -n "$S" ] || { echo "no session dir; create one and write it to captures/CURRENT" >&2; exit 1; }
mkdir -p "$S"
date -u +%Y-%m-%dT%H:%M:%SZ > "$S/$LABEL-time.txt"
system_profiler SPUSBHostDataType -json > "$S/$LABEL-usb.json"
ioreg -p IOUSB -l -w 0 > "$S/$LABEL-ioreg-usb.txt"
ioreg -l -w 0 > "$S/$LABEL-ioreg-full.txt"
ifconfig -a > "$S/$LABEL-ifconfig.txt"
/usr/bin/log show --last 2m --style compact \
  --predicate 'subsystem CONTAINS[c] "usb" OR process == "kernel"' > "$S/$LABEL-log.txt" 2>&1 || true
( cd research/dji && .venv/bin/python -m fpv_probe discover --all \
    --libusb /opt/homebrew/lib/libusb-1.0.dylib ) > "$S/$LABEL-fpv_probe.json" || \
  echo "fpv_probe exit=$?" >> "$S/$LABEL-time.txt"
echo "$S/$LABEL"
