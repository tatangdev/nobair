# SPDX-License-Identifier: GPL-2.0-or-later
"""Command-line interface. JSON on stdout, diagnostics on stderr.

Exit codes:
  0  enumeration succeeded (discover), or exactly one device selected (inspect)
  1  backend error (PyUSB/libusb missing, permission, timeout, bad fixture)
  2  inspect: no matching DJI device
  3  inspect: ambiguous match (more than one DJI device); refine selection
  4  command intentionally not implemented/enabled (capture)
  5  handshake refused by a safety precondition (conflicting process, bad plan)
  6  handshake ran but stopped early (no/mismatched/error reply, transport error)
"""

from __future__ import annotations

import argparse
import datetime as _dt
import json
import platform
import sys
import threading
from typing import Any, Callable, Dict, List, Optional, Sequence

from . import __version__
from .analysis import is_dji, select, summarize
from .backend import BackendError, FixtureBackend, PyUsbBackend
from .descriptors import DescriptorError, Device

EXIT_OK, EXIT_BACKEND, EXIT_NO_DEVICE, EXIT_AMBIGUOUS, EXIT_DISABLED = 0, 1, 2, 3, 4
EXIT_REFUSED, EXIT_STOPPED = 5, 6

DISABLED_MESSAGE = {
    "capture": "capture is not implemented. It requires a proven video transport first.",
}


def _envelope(command: str, backend_name: str) -> Dict[str, Any]:
    return {
        "tool": "fpv_probe",
        "version": __version__,
        "command": command,
        "backend": backend_name,
        "timestamp_utc": _dt.datetime.now(_dt.timezone.utc).replace(microsecond=0).isoformat(),
        "host": {"system": platform.system(), "release": platform.release(),
                 "machine": platform.machine(), "python": platform.python_version()},
        "usb_writes": 0,
    }


def run_with_timeout(fn: Callable[[], List[Device]], timeout: float) -> List[Device]:
    box: Dict[str, Any] = {}

    def target():
        try:
            box["value"] = fn()
        except BaseException as exc:  # re-raised in caller thread
            box["error"] = exc

    t = threading.Thread(target=target, name="fpv-probe-enumerate", daemon=True)
    t.start()
    t.join(timeout)
    if t.is_alive():
        raise BackendError(f"enumeration did not finish within {timeout:g}s")
    if "error" in box:
        raise box["error"]
    return box["value"]


def build_parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(
        prog="python -m fpv_probe",
        description="Read-only USB descriptor discovery for DJI Goggles 2 research. "
                    "Never opens, claims, configures, resets or writes to devices.")
    p.add_argument("--version", action="version", version=f"fpv_probe {__version__}")
    sub = p.add_subparsers(dest="command", required=True)

    def common(sp):
        src = sp.add_mutually_exclusive_group()
        src.add_argument("--fixture", metavar="JSON", help="read devices from a fixture file instead of USB")
        src.add_argument("--libusb", metavar="PATH", help="explicit libusb-1.0 dylib path")
        sp.add_argument("--timeout", type=float, default=10.0,
                        help="enumeration wall-clock timeout in seconds (default 10)")
        sp.add_argument("--compact", action="store_true", help="single-line JSON")

    d = sub.add_parser("discover", help="list DJI devices (VID 2ca3) with descriptors")
    common(d)
    d.add_argument("--all", action="store_true",
                   help="also list non-DJI devices (VID:PID and speed only, no descriptors)")

    i = sub.add_parser("inspect", help="detailed descriptors for exactly one DJI device")
    common(i)
    i.add_argument("--bus", type=int)
    i.add_argument("--address", type=int)
    i.add_argument("--vid-pid", metavar="VVVV:PPPP")

    h = sub.add_parser("handshake",
                       help="H1 MI04 heartbeat+identity. Dry run by default (no USB access); "
                            "--execute transmits 2 DUML requests and needs explicit user approval")
    h.add_argument("--execute", action="store_true",
                   help="actually claim MI04 and send the two requests (APPROVAL REQUIRED)")
    h.add_argument("--libusb", metavar="PATH")
    h.add_argument("--bus", type=int)
    h.add_argument("--address", type=int)
    h.add_argument("--seq-start", type=int, default=0)
    h.add_argument("--listen", type=float, default=3.0, help="passive listen after identity, s (<=5)")
    h.add_argument("--raw-out", metavar="FILE",
                   help="append received bytes to FILE (put it under captures/, gitignored)")
    h.add_argument("--compact", action="store_true")

    r = sub.add_parser("identity-reply",
                       help="H2b stage A: heartbeat + ONE reply to the goggles' 00/81 probe, then observe. "
                            "Dry run by default; --execute needs explicit user approval")
    r.add_argument("--execute", action="store_true",
                   help="actually claim MI04 and send 2 frames (APPROVAL REQUIRED)")
    r.add_argument("--libusb", metavar="PATH")
    r.add_argument("--bus", type=int)
    r.add_argument("--address", type=int)
    r.add_argument("--seq-start", type=int, default=0)
    r.add_argument("--listen", type=float, default=4.0, help="passive listen after the reply, s (<=5)")
    r.add_argument("--raw-out", metavar="FILE")
    r.add_argument("--compact", action="store_true")

    g = sub.add_parser("register",
                       help="H2b stage B: identity exchange + 00/88 registration, then bounded listen. "
                            "Dry run by default; --execute needs explicit user approval")
    g.add_argument("--execute", action="store_true", help="APPROVAL REQUIRED")
    g.add_argument("--libusb", metavar="PATH")
    g.add_argument("--bus", type=int)
    g.add_argument("--address", type=int)
    g.add_argument("--seq-start", type=int, default=0)
    g.add_argument("--listen", type=float, default=15.0, help="listen after registration, s (<=15)")
    g.add_argument("--passive-extra", action="store_true",
                   help="B3a: also claim MI03/MI05/MI06/MI07 and ONLY read their IN endpoints")
    g.add_argument("--version-variant", choices=["g2-capture", "third-eye-g3", "dji-fly-1.21.4"], default="g2-capture",
                   help="B3b: version request payload (documented forms only)")
    g.add_argument("--app-source", choices=["10/1", "2/0"], default="10/1",
                   help="sender address for register/version only (B4: 2/0 = mobile app address)")
    g.add_argument("--back-to-back", action="store_true",
                   help="B5b: send the version request right after register (timing change only)")
    g.add_argument("--camcap", action="store_true",
                   help="B5c (PENDING APPROVAL): 00/99 camcap_common to 8/1, <=3x at 5 s")
    g.add_argument("--continue-after-version-reject", action="store_true",
                   help="B2: keep listening if the version request is not answered with 1d (no new frames sent)")
    g.add_argument("--raw-out", metavar="FILE")
    g.add_argument("--compact", action="store_true")

    n = sub.add_parser("rndis", help="R1: userspace RNDIS link (a) / DJI UDP 9003 session (b). "
                                     "Dry run by default; --execute needs explicit user approval")
    n.add_argument("--stage", choices=["a", "b"], required=True)
    n.add_argument("--execute", action="store_true", help="APPROVAL REQUIRED")
    n.add_argument("--libusb", metavar="PATH")
    n.add_argument("--bus", type=int)
    n.add_argument("--address", type=int)
    n.add_argument("--listen", type=float, default=10.0, help="a: census seconds (<=10); b: listen after reply (<=15)")
    n.add_argument("--h264-out", metavar="FILE", help="b: write reassembled units (gitignored captures/ only)")
    n.add_argument("--compact", action="store_true")

    sub.add_parser("capture", help=f"NOT ENABLED: {DISABLED_MESSAGE['capture']}")
    return p


def main(argv: Optional[Sequence[str]] = None, backend_factory=None, out=None, err=None) -> int:
    out = out or sys.stdout
    err = err or sys.stderr
    args = build_parser().parse_args(argv)

    if args.command in DISABLED_MESSAGE:
        print(f"fpv_probe: {DISABLED_MESSAGE[args.command]}", file=err)
        return EXIT_DISABLED
    if args.command == "rndis":
        return run_rndis(args, out, err, link_factory=backend_factory)
    if args.command in ("handshake", "identity-reply", "register"):
        return run_handshake(args, out, err, transport_factory=backend_factory)

    if args.timeout <= 0:
        print("fpv_probe: --timeout must be positive", file=err)
        return EXIT_BACKEND

    if backend_factory is not None:
        backend = backend_factory(args)
    elif args.fixture:
        backend = FixtureBackend(args.fixture)
    else:
        backend = PyUsbBackend(libusb_path=args.libusb)

    doc = _envelope(args.command, backend.name)
    try:
        devices = run_with_timeout(backend.enumerate, args.timeout)
    except (BackendError, DescriptorError) as exc:
        doc.update(status="error", error=str(exc))
        _emit(doc, out, args.compact)
        print(f"fpv_probe: {exc}", file=err)
        return EXIT_BACKEND

    if args.command == "discover":
        dji = [summarize(d) for d in devices if is_dji(d)]
        doc["status"] = "found" if dji else "no_dji_device"
        doc["dji_device_count"] = len(dji)
        doc["devices"] = dji
        if len(dji) > 1:
            doc["warning"] = "multiple DJI devices present; use inspect with --bus/--address"
        if args.all:
            doc["other_devices"] = [{"vid_pid": d.vid_pid, "bus": d.bus, "address": d.address,
                                     "speed": d.speed} for d in devices if not is_dji(d)]
        if not dji:
            print("fpv_probe: no DJI (VID 2ca3) device found. Check data cable, adapter and power.", file=err)
        _emit(doc, out, args.compact)
        return EXIT_OK

    sel = select(devices, bus=args.bus, address=args.address, vid_pid=args.vid_pid)
    doc["status"] = sel["status"]
    if sel["status"] == "ok":
        doc["device"] = summarize(sel["device"])
        _emit(doc, out, args.compact)
        return EXIT_OK
    doc["candidates"] = sel["candidates"]
    _emit(doc, out, args.compact)
    if sel["status"] == "ambiguous":
        print("fpv_probe: more than one DJI device matches; refusing to guess.", file=err)
        return EXIT_AMBIGUOUS
    print("fpv_probe: no matching DJI device.", file=err)
    return EXIT_NO_DEVICE


def _emit(doc: Dict[str, Any], out, compact: bool) -> None:
    if compact:
        out.write(json.dumps(doc, sort_keys=False, separators=(",", ":")) + "\n")
    else:
        out.write(json.dumps(doc, indent=2) + "\n")
    out.flush()


def run_handshake(args, out, err, transport_factory=None, conflict_check=None, readers_factory=None) -> int:
    from . import handshake, identity_reply, mi04, registration

    command = getattr(args, "command", "handshake")
    experiment = {"identity-reply": identity_reply, "register": registration}.get(command, handshake)
    doc = _envelope(command, "pyusb" if args.execute else "none")
    try:
        kw = {}
        if getattr(args, "continue_after_version_reject", False):
            kw["continue_after_version_reject"] = True
        for flag in ("back_to_back", "camcap"):
            if getattr(args, flag, False):
                kw[flag] = True
        if getattr(args, "app_source", None):
            kw["app_source"] = args.app_source
        if getattr(args, "version_variant", None):
            kw["version_variant"] = args.version_variant
        plan = experiment.Plan(seq_start=args.seq_start, listen_s=args.listen, **kw)
    except ValueError as exc:
        doc.update(status="refused", error=str(exc))
        _emit(doc, out, args.compact)
        print(f"fpv_probe: {exc}", file=err)
        return EXIT_REFUSED
    doc["plan"] = plan.describe()
    if not args.execute:
        doc["status"] = "dry_run"
        doc["note"] = "No USB access performed. Re-run with --execute only after explicit approval."
        _emit(doc, out, args.compact)
        return EXIT_OK

    conflicts = (conflict_check or mi04.conflicting_processes)()
    if conflicts:
        doc.update(status="refused", error="conflicting processes hold or may hold the goggles",
                   conflicts=conflicts)
        _emit(doc, out, args.compact)
        print("fpv_probe: quit DJI Assistant 2 first: " + "; ".join(conflicts), file=err)
        return EXIT_REFUSED

    sink_fh = open(args.raw_out, "ab") if args.raw_out else None
    transport = None
    readers = None
    try:
        try:
            if transport_factory is not None:
                transport = transport_factory(args)
            else:
                transport = mi04.Mi04Transport.open(args.libusb, args.bus, args.address)
        except Exception as exc:
            doc.update(status="error", error=f"open/claim failed: {exc}", usb_writes=0)
            _emit(doc, out, args.compact)
            print(f"fpv_probe: {exc}", file=err)
            return EXIT_BACKEND
        if getattr(args, "passive_extra", False):
            prefix = args.raw_out[:-4] if args.raw_out and args.raw_out.endswith(".bin") else args.raw_out
            readers = (readers_factory or mi04.PassiveReaders.from_transport)(transport, raw_prefix=prefix)
            doc["passive_extra"] = {"interfaces": "MI03/MI05/MI06/MI07 IN only"}
            readers.start()
        res = experiment.run(transport, plan, raw_sink=sink_fh.write if sink_fh else None)
    finally:
        if readers is not None:
            try:
                readers.stop()
                doc["passive_extra"]["results"] = readers.summary()
            except Exception as exc:
                print(f"fpv_probe: passive reader stop failed: {exc}", file=err)
        if transport is not None:
            try:
                transport.close()
            except Exception as exc:  # report but do not mask the result
                print(f"fpv_probe: release failed: {exc}", file=err)
        if sink_fh:
            sink_fh.close()
    doc["usb_writes"] = res.usb_writes
    doc["status"] = res.status
    doc["result"] = res.to_json()
    doc["interpretation"] = ("Control exchange only. This is not evidence of video output.")
    _emit(doc, out, args.compact)
    return EXIT_OK if res.status.startswith("completed") else EXIT_STOPPED


def run_rndis(args, out, err, link_factory=None, conflict_check=None) -> int:
    from . import mi04, rndis_usb

    doc = _envelope(f"rndis-{args.stage}", "pyusb" if args.execute else "none")
    limit = 10.0 if args.stage == "a" else 15.0
    if not 0 < args.listen <= limit:
        doc.update(status="refused", error=f"--listen must be in (0, {limit:g}]")
        _emit(doc, out, args.compact)
        return EXIT_REFUSED
    doc["plan"] = rndis_usb.describe(args.stage)
    if not args.execute:
        doc["status"] = "dry_run"
        doc["note"] = "No USB access performed. Re-run with --execute only after explicit approval."
        _emit(doc, out, args.compact)
        return EXIT_OK
    conflicts = (conflict_check or mi04.conflicting_processes)()
    if conflicts:
        doc.update(status="refused", error="conflicting processes", conflicts=conflicts)
        _emit(doc, out, args.compact)
        print("fpv_probe: quit DJI Assistant 2 first: " + "; ".join(conflicts), file=err)
        return EXIT_REFUSED
    sink = open(args.h264_out, "ab") if (args.stage == "b" and args.h264_out) else None
    link = None
    try:
        try:
            link = (link_factory or (lambda a: rndis_usb.open_link(a.libusb, a.bus, a.address)))(args)
        except Exception as exc:
            doc.update(status="error", error=f"open/claim failed: {exc}")
            _emit(doc, out, args.compact)
            print(f"fpv_probe: {exc}", file=err)
            return EXIT_BACKEND
        res = rndis_usb.run(link, args.stage, listen_s=args.listen, h264_sink=sink.write if sink else None)
    finally:
        if link is not None:
            link.close()
            doc["release_events"] = list(link.events)
        if sink:
            sink.close()
    doc["usb_writes"] = res.writes.get("control", 0) + res.writes.get("bulk", 0)
    doc["status"] = res.status
    doc["result"] = res.to_json()
    doc["interpretation"] = ("Network/session evidence only. Not video success unless reassembled units "
                             "decode as moving video matching the live goggles view (L3).")
    _emit(doc, out, args.compact)
    return EXIT_OK if res.status == "completed" else EXIT_STOPPED
