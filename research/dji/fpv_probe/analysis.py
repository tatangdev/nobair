# SPDX-License-Identifier: GPL-2.0-or-later
"""Classify discovered devices against upstream-reported DJI USB profiles.

Profiles here are *references from upstream sources*, not assumptions about
the local device. See docs/research/source-index.md for provenance.
"""

from __future__ import annotations

from typing import Any, Dict, List, Optional, Sequence

from .descriptors import Device, Interface

DJI_VENDOR_ID = 0x2CA3

# Known DJI PIDs from reviewed sources. Model attribution is deliberately vague:
# Goggles 2, Goggles 3 and N3 all report 2ca3:0020 in PC mode.
KNOWN_DJI_PIDS: Dict[int, Dict[str, str]] = {
    0x0020: {
        "mode": "pc",
        "note": "PC-mode composite (RNDIS + mass storage + vendor bulk). Reported for "
                "Goggles 2, Goggles 3, Goggles N3 and O4 air unit; model needs identity read to confirm.",
    },
    0x1002: {
        "mode": "mfi",
        "note": "MFi/iAP identity reported only after an Apple-device role switch (N3, G3, Mavic RC). "
                "Not expected on a plain Mac host connection.",
    },
    0x001F: {
        "mode": "pc-legacy",
        "note": "Older DJI devices (e.g. DJI FPV Goggles V1/V2, Mavic Pro). NOT DJI Goggles 2.",
    },
}

# Reference: goggles-bridge docs/PROTOCOL.md @ f153064 (G2 fw 01.11/01.12/01.14).
REFERENCE_MI04 = {
    "number": 4,
    "class": "ff/43/01",
    "endpoints": {(0x04, "out", "bulk", 512), (0x85, "in", "bulk", 512)},
}

VENDOR_BULK_CLASS = "ff/43/01"


def is_dji(device: Device) -> bool:
    return device.vendor_id == DJI_VENDOR_ID


def _endpoint_set(intf: Interface):
    return {(e.address, e.direction, e.transfer_type, e.max_packet_size & 0x7FF)
            for e in intf.endpoints}


def check_mi04(device: Device) -> Dict[str, Any]:
    """Compare the device's interface 4 with the upstream reference. Read-only."""
    result: Dict[str, Any] = {"reference": "goggles-bridge PROTOCOL.md MI04 ff/43/01, OUT 0x04/512, IN 0x85/512"}
    candidates: List[Interface] = []
    for cfg in device.configurations:
        candidates.extend(i for i in cfg.interfaces
                          if i.number == REFERENCE_MI04["number"] and i.alternate == 0)
    if not candidates:
        result.update(matches=False, reason="no interface 4 alt 0 in any configuration")
        return result
    if len(candidates) > 1:
        result.update(matches=False, reason="interface 4 present in multiple configurations; ambiguous")
        return result
    intf = candidates[0]
    diffs = []
    if intf.class_triple != REFERENCE_MI04["class"]:
        diffs.append(f"class {intf.class_triple} != {REFERENCE_MI04['class']}")
    got, want = _endpoint_set(intf), REFERENCE_MI04["endpoints"]
    if got != want:
        diffs.append("endpoints differ: got " + ", ".join(
            f"0x{a:02x}/{d}/{t}/{m}" for a, d, t, m in sorted(got)))
    result.update(matches=not diffs, differences=diffs)
    return result


def summarize(device: Device) -> Dict[str, Any]:
    out = device.to_json()
    if is_dji(device):
        known = KNOWN_DJI_PIDS.get(device.product_id)
        out["dji"] = {
            "known_pid": known is not None,
            "mode_hint": known["mode"] if known else "unknown",
            "note": known["note"] if known else "Unrecognised DJI PID; record descriptors and do not assume a model.",
            "vendor_bulk_interfaces": sorted(
                {i.number for c in device.configurations for i in c.interfaces
                 if i.class_triple == VENDOR_BULK_CLASS}),
            "mi04_check": check_mi04(device),
            "model_identified": False,
            "model_note": "Descriptors cannot distinguish Goggles 2 from Goggles 3/N3; "
                          "a DUML identity read (approval-gated) is required.",
        }
    return out


def select(devices: Sequence[Device], bus: Optional[int] = None, address: Optional[int] = None,
           vid_pid: Optional[str] = None) -> Dict[str, Any]:
    """Select exactly one DJI device. Fails closed on zero or many matches."""
    pool = [d for d in devices if is_dji(d)]
    if vid_pid:
        pool = [d for d in pool if d.vid_pid == vid_pid.lower()]
    if bus is not None:
        pool = [d for d in pool if d.bus == bus]
    if address is not None:
        pool = [d for d in pool if d.address == address]
    if not pool:
        return {"status": "no_device", "device": None, "candidates": []}
    if len(pool) > 1:
        return {"status": "ambiguous", "device": None,
                "candidates": [{"vid_pid": d.vid_pid, "bus": d.bus, "address": d.address} for d in pool]}
    return {"status": "ok", "device": pool[0], "candidates": []}
