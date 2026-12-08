# SPDX-License-Identifier: GPL-2.0-or-later
"""H1: bounded MI04 heartbeat + identity exchange (PC mode, Mac = USB host).

Exactly two requests, both documented for Goggles 2 by goggles-bridge
(docs/PROTOCOL.md:31-39, evidence/pc-control-session.json):

    heartbeat  00/00  10/1 -> 28/0  ack 2  payload 00 00 20 00 00 00
    identity   00/ff  10/1 -> 28/1  ack 2  payload 00

No simulator-mode command, no answers to goggles requests, no retries. The
session stops on the first missing, mismatched or non-zero-status reply, on a
transport error, or at the hard time cap. Everything else the goggles send is
only counted. A successful H1 is a control result, never evidence of video.
"""

from __future__ import annotations

import time
from dataclasses import dataclass, field
from typing import Any, Callable, Dict, List, Optional, Protocol

from . import duml

PC_HOST = duml.addr(10, 1)
GOGGLES_SYS = duml.addr(28, 0)
GOGGLES_ID = duml.addr(28, 1)

HEARTBEAT_PAYLOAD = bytes.fromhex("000020000000")
IDENTITY_PAYLOAD = bytes.fromhex("00")

HARD_CAP_S = 10.0
MIN_WRITE_INTERVAL_S = 0.5  # <= 2 Hz
READ_CHUNK = 4096


class Transport(Protocol):
    def write(self, data: bytes, timeout_ms: int) -> int: ...
    def read(self, size: int, timeout_ms: int) -> bytes: ...
    def close(self) -> None: ...


class TransportError(RuntimeError):
    pass


@dataclass
class Plan:
    seq_start: int = 0
    reply_timeout_s: float = 1.0
    listen_s: float = 3.0
    read_timeout_ms: int = 200

    def __post_init__(self):
        if not 0 <= self.seq_start <= 0xFFFE:
            raise ValueError("seq_start out of range")
        if not 0 < self.reply_timeout_s <= 2.0:
            raise ValueError("reply_timeout_s must be in (0, 2]")
        if not 0 <= self.listen_s <= 5.0:
            raise ValueError("listen_s must be in [0, 5]")
        if not 50 <= self.read_timeout_ms <= 1000:
            raise ValueError("read_timeout_ms must be in [50, 1000]")
        worst = 2 * (self.reply_timeout_s + MIN_WRITE_INTERVAL_S) + self.listen_s
        if worst > HARD_CAP_S:
            raise ValueError(f"plan could exceed the {HARD_CAP_S:g}s cap")

    def requests(self) -> List[duml.Frame]:
        return [
            duml.Frame(PC_HOST, GOGGLES_SYS, self.seq_start, 0x00, 0x00, HEARTBEAT_PAYLOAD, ack_type=2),
            duml.Frame(PC_HOST, GOGGLES_ID, self.seq_start + 1, 0x00, 0xFF, IDENTITY_PAYLOAD, ack_type=2),
        ]

    def describe(self) -> Dict[str, Any]:
        reqs = self.requests()
        return {
            "hypothesis": "H1",
            "interface": "MI04 (ff/43/01), OUT 0x04, IN 0x85; claim only, no set_configuration/detach/reset",
            "requests": [dict(name=n, hex=duml.encode(f).hex(), **f.summary())
                         for n, f in zip(("heartbeat", "identity"), reqs)],
            "expected_replies": [
                "heartbeat: response 00/00 from 28/0 to 10/1, same seq, status 00",
                "identity: response 00/ff from 28/1 to 10/1, same seq, status 00 + ASCII like 'E3T ZV900 AC <build date>'",
            ],
            "reply_timeout_s": self.reply_timeout_s,
            "min_write_interval_s": MIN_WRITE_INTERVAL_S,
            "passive_listen_s": self.listen_s,
            "hard_cap_s": HARD_CAP_S,
            "never_sent": ["simulator mode 0b/1a", "replies to goggles requests (e.g. 00/81)", "retries"],
        }


@dataclass
class Result:
    status: str = "not_started"
    stop_reason: Optional[str] = None
    usb_writes: int = 0
    bytes_written: int = 0
    bytes_read: int = 0
    exchanges: List[Dict[str, Any]] = field(default_factory=list)
    unsolicited: Dict[str, int] = field(default_factory=dict)
    unsolicited_examples: Dict[str, Dict[str, Any]] = field(default_factory=dict)
    splitter: Dict[str, int] = field(default_factory=dict)
    duration_s: float = 0.0

    def to_json(self) -> Dict[str, Any]:
        return dict(self.__dict__)


def _key(f: duml.Frame) -> str:
    kind = "rsp" if f.response else "req"
    return f"{duml.fmt_addr(f.src)}->{duml.fmt_addr(f.dst)} {f.cmd} {kind} ack{f.ack_type}"


def _printable(b: bytes) -> str:
    return "".join(chr(c) if 32 <= c < 127 else "." for c in b)


def run(transport: Transport, plan: Plan, clock: Callable[[], float] = time.monotonic,
        sleep: Callable[[float], None] = time.sleep,
        raw_sink: Optional[Callable[[bytes], None]] = None) -> Result:
    res = Result(status="running")
    splitter = duml.StreamSplitter()
    t0 = clock()
    deadline = t0 + HARD_CAP_S
    last_write = None

    def note(frame: duml.Frame) -> None:
        k = _key(frame)
        res.unsolicited[k] = res.unsolicited.get(k, 0) + 1
        if k not in res.unsolicited_examples:
            res.unsolicited_examples[k] = {"payload_len": len(frame.payload),
                                           "payload_ascii_prefix": _printable(frame.payload[:40])}

    backlog: List[duml.Frame] = []

    def pump(until: float, waiting_for: Optional[duml.Frame]) -> Optional[duml.Frame]:
        while True:
            while backlog:
                frame = backlog.pop(0)
                if waiting_for is not None and frame.response and frame.seq == waiting_for.seq:
                    return frame
                note(frame)
            if clock() >= min(until, deadline):
                return None
            try:
                data = transport.read(READ_CHUNK, plan.read_timeout_ms)
            except Exception as exc:  # transport-specific errors
                raise TransportError(str(exc)) from exc
            if not data:
                continue
            res.bytes_read += len(data)
            if raw_sink:
                raw_sink(data)
            backlog.extend(splitter.feed(data))

    try:
        for name, req in zip(("heartbeat", "identity"), plan.requests()):
            if last_write is not None:
                wait = MIN_WRITE_INTERVAL_S - (clock() - last_write)
                if wait > 0:
                    sleep(wait)
            if clock() >= deadline:
                res.status, res.stop_reason = "stopped", "time_cap"
                break
            raw = duml.encode(req)
            try:
                n = transport.write(raw, 1000)
            except Exception as exc:
                raise TransportError(str(exc)) from exc
            last_write = clock()
            res.usb_writes += 1
            res.bytes_written += n
            entry: Dict[str, Any] = {"name": name, "request": req.summary(), "request_hex": raw.hex(),
                                     "sent_at_s": round(last_write - t0, 4)}
            res.exchanges.append(entry)
            if n != len(raw):
                res.status, res.stop_reason = "stopped", f"short_write_{name}"
                break
            reply = pump(last_write + plan.reply_timeout_s, req)
            if reply is None:
                res.status, res.stop_reason = "stopped", f"no_reply_{name}"
                break
            entry["reply"] = reply.summary()
            entry["reply_hex"] = duml.encode(reply).hex()
            entry["reply_after_ms"] = round((clock() - last_write) * 1000, 1)
            if not duml.is_reply_to(reply, req):
                res.status, res.stop_reason = "stopped", f"mismatched_reply_{name}"
                break
            status = duml.reply_status(reply)
            entry["reply_status"] = None if status is None else f"{status:02x}"
            if status != 0:
                res.status, res.stop_reason = "stopped", f"error_status_{name}"
                break
            if name == "identity":
                entry["identity_ascii"] = _printable(reply.payload[1:])
        else:
            pump(clock() + plan.listen_s, None)
            res.status = "completed"
    except TransportError as exc:
        res.status, res.stop_reason = "stopped", f"transport_error: {exc}"
    finally:
        res.splitter = {"skipped_bytes": splitter.skipped_bytes, "crc_errors": splitter.crc_errors,
                        "pending_bytes": splitter.pending}
        res.duration_s = round(clock() - t0, 3)
    return res
