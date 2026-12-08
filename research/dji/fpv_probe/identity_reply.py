# SPDX-License-Identifier: GPL-2.0-or-later
"""H2b stage A: answer ONE goggles `00/81` identity probe on PC-mode MI04.

Question: does the mobile identity state machine progress on PC MI04? On
mobile, answering `00/81` makes the goggles send `00/82` (third-eye
PROTOCOL.md 6.3, G3). Stage A only observes whether that happens. It sends:

  1. heartbeat 00/00 10/1 -> 28/0 (same frame as H1), wait for status 00
  2. wait (<= 3 s) for a 00/81 request from 28/5 to 10/1 with ack type 2 whose
     64-byte record matches the one observed in H1 (name "ZV900", 05 1c at
     offsets 32 and 40, zeros elsewhere); stop without replying otherwise
  3. ONE response 00/81 10/1 -> 28/5, same seq, ack type 0, 64-byte "APP"
     record in third-eye's layout (status, name[32], field A 00 02, field B
     echoed from the goggles' record, zero padding)
  4. passive listen (<= 5 s), counting what the goggles send

Not sent: registration 00/88, replies to 00/82 or anything else, simulator
mode, retries. Hard cap 10 s, <= 2 writes, >= 0.5 s between writes.
The reply layout is unverified for G2 (see logiclink-and-registration.md §5).
"""

from __future__ import annotations

import time
from dataclasses import dataclass
from typing import Any, Callable, Dict, Optional

from . import duml
from .handshake import (GOGGLES_SYS, HARD_CAP_S, HEARTBEAT_PAYLOAD, MIN_WRITE_INTERVAL_S,
                        PC_HOST, READ_CHUNK, Result, Transport, TransportError, _key, _printable)

GOGGLES_IDENT = duml.addr(28, 5)
RECORD_LEN = 64
EXPECTED_NAME = b"ZV900"
EXPECTED_FIELD = bytes.fromhex("051c000000000000")
APP_NAME = b"APP"
FIELD_A = bytes.fromhex("0002000000000000")


def goggles_record_ok(payload: bytes) -> Optional[str]:
    """Return None if the 00/81 record matches the H1 observation, else a reason."""
    if len(payload) != RECORD_LEN:
        return f"record length {len(payload)} != {RECORD_LEN}"
    if payload[:32].rstrip(b"\0") != EXPECTED_NAME or any(payload[len(EXPECTED_NAME):32]):
        return f"unexpected name {payload[:32]!r}"
    if payload[32:40] != EXPECTED_FIELD or payload[40:48] != EXPECTED_FIELD:
        return f"unexpected fields {payload[32:48].hex()}"
    if any(payload[48:]):
        return "non-zero tail"
    return None


def reply_payload(goggles_record: bytes) -> bytes:
    out = b"\x00" + APP_NAME.ljust(32, b"\0") + FIELD_A + goggles_record[40:48]
    return out.ljust(RECORD_LEN, b"\0")


def build_reply(request: duml.Frame) -> duml.Frame:
    return duml.Frame(src=request.dst, dst=request.src, seq=request.seq, cmd_set=0x00, cmd_id=0x81,
                      payload=reply_payload(request.payload), response=True, ack_type=0)


def _example_request() -> duml.Frame:
    rec = EXPECTED_NAME.ljust(32, b"\0") + EXPECTED_FIELD + EXPECTED_FIELD
    return duml.Frame(GOGGLES_IDENT, PC_HOST, 0x02CD, 0x00, 0x81, rec.ljust(RECORD_LEN, b"\0"), ack_type=2)


@dataclass
class Plan:
    reply_timeout_s: float = 1.0
    probe_wait_s: float = 3.0
    listen_s: float = 4.0
    read_timeout_ms: int = 200
    seq_start: int = 0

    def __post_init__(self):
        if not 0 < self.reply_timeout_s <= 2.0:
            raise ValueError("reply_timeout_s must be in (0, 2]")
        if not 0 < self.probe_wait_s <= 3.0:
            raise ValueError("probe_wait_s must be in (0, 3]")
        if not 0 <= self.listen_s <= 5.0:
            raise ValueError("listen_s must be in [0, 5]")
        if not 50 <= self.read_timeout_ms <= 1000:
            raise ValueError("read_timeout_ms must be in [50, 1000]")
        if not 0 <= self.seq_start <= 0xFFFF:
            raise ValueError("seq_start out of range")
        if self.reply_timeout_s + MIN_WRITE_INTERVAL_S + self.probe_wait_s + self.listen_s > HARD_CAP_S:
            raise ValueError(f"plan could exceed the {HARD_CAP_S:g}s cap")

    def heartbeat(self) -> duml.Frame:
        return duml.Frame(PC_HOST, GOGGLES_SYS, self.seq_start, 0x00, 0x00, HEARTBEAT_PAYLOAD, ack_type=2)

    def describe(self) -> Dict[str, Any]:
        ex = build_reply(_example_request())
        return {
            "hypothesis": "H2b stage A (identity reply only)",
            "interface": "MI04 (ff/43/01), OUT 0x04, IN 0x85; claim only",
            "writes": [
                {"name": "heartbeat", "hex": duml.encode(self.heartbeat()).hex(), **self.heartbeat().summary()},
                {"name": "identity_reply", "note": "seq echoes the goggles' 00/81; example uses seq 0x02cd",
                 "payload_hex": ex.payload.hex(), "example_hex": duml.encode(ex).hex(), **ex.summary()},
            ],
            "reply_only_if": "00/81 from 28/5 to 10/1, ack 2, 64-byte record == H1 observation",
            "observe": "does 00/82 (or anything new, e.g. 00/88) follow within listen window",
            "never_sent": ["00/88 registration", "replies to 00/82 or other requests",
                           "simulator mode", "retries"],
            "probe_wait_s": self.probe_wait_s, "listen_s": self.listen_s, "hard_cap_s": HARD_CAP_S,
        }


def run(transport: Transport, plan: Plan, clock: Callable[[], float] = time.monotonic,
        sleep: Callable[[float], None] = time.sleep,
        raw_sink: Optional[Callable[[bytes], None]] = None) -> Result:
    res = Result(status="running")
    splitter = duml.StreamSplitter()
    t0 = clock()
    deadline = t0 + HARD_CAP_S
    first_seen: Dict[str, float] = {}
    after = {"reply_sent": False, "00/82": 0, "00/81": 0, "new_keys": []}
    keys_before: set = set()

    def note(f: duml.Frame) -> None:
        k = _key(f)
        res.unsolicited[k] = res.unsolicited.get(k, 0) + 1
        if after["reply_sent"]:
            if f.cmd in ("00/82", "00/81") and f.src == GOGGLES_IDENT:
                after[f.cmd] += 1
            if k not in keys_before and k not in after["new_keys"]:
                after["new_keys"].append(k)
        else:
            keys_before.add(k)
        if k not in res.unsolicited_examples:
            first_seen[k] = clock() - t0
            res.unsolicited_examples[k] = {"payload_len": len(f.payload),
                                           "payload_ascii_prefix": _printable(f.payload[:40]),
                                           "first_seen_s": round(first_seen[k], 3)}
            if f.cmd in ("00/82", "00/88"):
                res.unsolicited_examples[k]["payload_hex_prefix"] = f.payload[:64].hex()

    backlog: list = []

    def pump(until: float, want: Callable[[duml.Frame], bool]) -> Optional[duml.Frame]:
        while True:
            while backlog:
                f = backlog.pop(0)
                if want(f):
                    return f
                note(f)
            if clock() >= min(until, deadline):
                return None
            try:
                data = transport.read(READ_CHUNK, plan.read_timeout_ms)
            except Exception as exc:
                raise TransportError(str(exc)) from exc
            if not data:
                continue
            res.bytes_read += len(data)
            if raw_sink:
                raw_sink(data)
            backlog.extend(splitter.feed(data))

    def send(frame: duml.Frame, name: str) -> Dict[str, Any]:
        raw = duml.encode(frame)
        try:
            n = transport.write(raw, 1000)
        except Exception as exc:
            raise TransportError(str(exc)) from exc
        res.usb_writes += 1
        res.bytes_written += n
        entry = {"name": name, "request": frame.summary(), "request_hex": raw.hex(),
                 "sent_at_s": round(clock() - t0, 4)}
        res.exchanges.append(entry)
        if n != len(raw):
            raise TransportError(f"short write on {name}")
        return entry

    try:
        hb = plan.heartbeat()
        entry = send(hb, "heartbeat")
        last_write = clock()
        reply = pump(last_write + plan.reply_timeout_s, lambda f: f.response and f.seq == hb.seq)
        if reply is None:
            res.status, res.stop_reason = "stopped", "no_reply_heartbeat"
            return res
        entry["reply"] = reply.summary()
        if not duml.is_reply_to(reply, hb) or duml.reply_status(reply) != 0:
            res.status, res.stop_reason = "stopped", "bad_reply_heartbeat"
            return res

        probe = pump(clock() + plan.probe_wait_s,
                     lambda f: (not f.response and f.cmd == "00/81" and f.src == GOGGLES_IDENT
                                and f.dst == PC_HOST))
        if probe is None:
            res.status, res.stop_reason = "stopped", "no_00_81_probe"
            return res
        res.exchanges.append({"name": "goggles_probe", "frame": probe.summary(),
                              "hex": duml.encode(probe).hex()})
        if probe.ack_type != 2:
            res.status, res.stop_reason = "stopped", f"probe_ack_type_{probe.ack_type}"
            return res
        problem = goggles_record_ok(probe.payload)
        if problem:
            res.status, res.stop_reason = "stopped", f"unexpected_record: {problem}"
            return res

        wait = MIN_WRITE_INTERVAL_S - (clock() - last_write)
        if wait > 0:
            sleep(wait)
        if clock() >= deadline:
            res.status, res.stop_reason = "stopped", "time_cap"
            return res
        send(build_reply(probe), "identity_reply")
        after["reply_sent"] = True
        pump(clock() + plan.listen_s, lambda f: False)
        res.status = "completed"
    except TransportError as exc:
        res.status, res.stop_reason = "stopped", f"transport_error: {exc}"
    finally:
        res.splitter = {"skipped_bytes": splitter.skipped_bytes, "crc_errors": splitter.crc_errors,
                        "pending_bytes": splitter.pending}
        res.duration_s = round(clock() - t0, 3)
        res.exchanges.append({"name": "observation", "reply_sent": after["reply_sent"],
                              "00_82_after_reply": after["00/82"], "00_81_after_reply": after["00/81"],
                              "new_frame_kinds_after_reply": after["new_keys"]})
    return res
