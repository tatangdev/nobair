# SPDX-License-Identifier: GPL-2.0-or-later
"""H2b stage B: identity exchange + DJI Fly-style registration on PC-mode MI04.

Sequence (all from `10/1`; mobile uses `2/0`, which PC mode did not answer upstream):
  1. heartbeat 00/00 -> 28/0 (H1 frame), require status 00
  2. wait <= 3 s for 00/81 probe from 28/5 matching the H1 record; reply (stage A layout)
  3. wait <= 1 s for 00/82 from 28/5; reply `00` (ack 0, seq echo)
  4. 00/88 register -> 28/1, ack 2, payload from the G2 DJI Fly capture
     (o3-usb-decoder gold_app_seq.py:41); require reply payload `18 00 00 00`
  5. 00/88 version -> 28/1, ack 2, G2 capture payload (gold_app_seq.py:42);
     require reply status byte `1d` (third-eye: `1d 00 00 00`)
  6. bounded listen. Only these goggles requests are answered, with the same
     fixed payloads: 00/81 (APP record), 00/82 (`00`), 00/88 `19 00` heartbeat
     (`1a 00 00 00 00`). Everything else is counted, never answered.

Video detection is passive: frame-kind counts, byte rate, non-DUML bytes, and
scans for Annex-B start codes and the LogicLink video header in raw IN data.
Any detection is a lead, not success (L3 needs decodable moving frames).
"""

from __future__ import annotations

import time
from dataclasses import dataclass
from typing import Any, Callable, Dict, List, Optional

from . import duml
from .handshake import (GOGGLES_ID, GOGGLES_SYS, HEARTBEAT_PAYLOAD, PC_HOST, READ_CHUNK, Result,
                        Transport, TransportError, _key, _printable)
from .identity_reply import GOGGLES_IDENT, build_reply as build_81_reply, goggles_record_ok

HARD_CAP_S = 25.0
MIN_OWN_REQUEST_GAP_S = 0.5
MIN_ANY_WRITE_GAP_S = 0.2
MAX_WRITES = 60

REGISTER_PAYLOAD = bytes.fromhex("1700002300415050000000000002")
VERSION_PAYLOAD = bytes.fromhex("1d000100000000010600312e31352e")  # G2 DJI Fly capture (o3)
# third-eye pryer/app.py:121-142 (G3 handsets, DJI Fly "1.21.1"), documented bytes.
VERSION_PAYLOAD_THIRD_EYE = bytes.fromhex("1d000100000000010700312e32312e31")
# B5a: third-eye layout with the DJI Fly version DJI pairs with G2 fw 01.13 (official release notes).
VERSION_PAYLOAD_FLY_1_21_4 = bytes.fromhex("1d000100000000010700312e32312e34")
VERSION_VARIANTS = {"g2-capture": VERSION_PAYLOAD, "third-eye-g3": VERSION_PAYLOAD_THIRD_EYE,
                    "dji-fly-1.21.4": VERSION_PAYLOAD_FLY_1_21_4}
# B5c (pending approval): N3 + O4 Air Unit Pro start frame, dji_protocol usb_mobile_protocol.md:149-160.
# Byte 4 is a per-send counter ("increments by 1 or two on every send").
CAMCAP_DEST = duml.addr(8, 1)
CAMCAP_PAYLOAD = bytes.fromhex("02020000d507000000000013000d0063616d6361705f636f6d6d6f6e00000000")
CAMCAP_MAX_SENDS = 3
CAMCAP_INTERVAL_S = 5.0
ERROR_CODES_MIN = 0xC0  # OSDK DJI_CMD_RETURN_CODE errors start at 0xC0 (FILE_TRANSFER_BUSY)
# Sender for register/version only. 2/0 = mobile app address (third-eye 6.2, o3 gold_app_seq).
APP_SOURCES = {"10/1": duml.addr(10, 1), "2/0": duml.addr(2, 0)}
REGISTER_ACCEPTED = bytes.fromhex("18000000")
APP_HEARTBEAT_REQ = bytes.fromhex("1900")
APP_HEARTBEAT_RSP = bytes.fromhex("1a00000000")

ANNEXB_4 = b"\x00\x00\x00\x01"
LL_VIDEO = b"\x55\xcc\x4a\x57"


@dataclass
class Plan:
    listen_s: float = 15.0
    seq_start: int = 0
    read_timeout_ms: int = 200
    continue_after_version_reject: bool = False
    version_variant: str = "g2-capture"
    app_source: str = "10/1"
    back_to_back: bool = False
    camcap: bool = False

    def __post_init__(self):
        if not 0 <= self.listen_s <= 15.0:
            raise ValueError("listen_s must be in [0, 15]")
        if not 0 <= self.seq_start <= 0xFFFD:
            raise ValueError("seq_start out of range")
        if not 50 <= self.read_timeout_ms <= 1000:
            raise ValueError("read_timeout_ms must be in [50, 1000]")
        if self.app_source not in APP_SOURCES:
            raise ValueError(f"app_source must be one of {sorted(APP_SOURCES)}")
        if self.version_variant not in VERSION_VARIANTS:
            raise ValueError(f"version_variant must be one of {sorted(VERSION_VARIANTS)}")

    def camcap_frame(self, index: int) -> duml.Frame:
        if not 0 <= index < CAMCAP_MAX_SENDS:
            raise ValueError("camcap index out of range")
        payload = bytearray(CAMCAP_PAYLOAD)
        payload[4] = (payload[4] + index) & 0xFF
        return duml.Frame(PC_HOST, CAMCAP_DEST, (self.seq_start + 3 + index) & 0xFFFF, 0x00, 0x99,
                          bytes(payload), ack_type=2)

    def max_writes(self) -> int:
        return MAX_WRITES + (CAMCAP_MAX_SENDS if self.camcap else 0)

    def own_requests(self) -> List[duml.Frame]:
        s = self.seq_start
        return [
            duml.Frame(PC_HOST, GOGGLES_SYS, s, 0x00, 0x00, HEARTBEAT_PAYLOAD, ack_type=2),
            duml.Frame(APP_SOURCES[self.app_source], GOGGLES_ID, s + 1, 0x00, 0x88, REGISTER_PAYLOAD, ack_type=2),
            duml.Frame(APP_SOURCES[self.app_source], GOGGLES_ID, s + 2, 0x00, 0x88,
                       VERSION_VARIANTS[self.version_variant], ack_type=2),
        ]

    def describe(self) -> Dict[str, Any]:
        hb, reg, ver = self.own_requests()
        ex81 = duml.Frame(GOGGLES_IDENT, PC_HOST, 0x02CD, 0x00, 0x81,
                          (b"ZV900".ljust(32, b"\0") + bytes.fromhex("051c000000000000") * 2).ljust(64, b"\0"),
                          ack_type=2)
        ex82 = responder_reply(duml.Frame(GOGGLES_IDENT, PC_HOST, 0x02CE, 0x00, 0x82, ex81.payload, ack_type=2))
        ex88 = responder_reply(duml.Frame(GOGGLES_ID, PC_HOST, 0x0100, 0x00, 0x88, APP_HEARTBEAT_REQ, ack_type=2))
        return {
            "hypothesis": "H2b stage B (registration)",
            "interface": "MI04 only (ff/43/01), OUT 0x04, IN 0x85; claim only",
            "own_requests": [dict(name=n, hex=duml.encode(f).hex(), payload_hex=f.payload.hex(), **f.summary())
                             for n, f in zip(("heartbeat", "register", "version"), (hb, reg, ver))],
            "responses_to_goggles (seq echoes the request; examples)": {
                "00/81 -> APP record": duml.encode(build_81_reply(ex81)).hex(),
                "00/82 -> 00": duml.encode(ex82).hex(),
                "00/88 '19 00' -> '1a 00 00 00 00'": duml.encode(ex88).hex(),
            },
            "gates": ["heartbeat status 00", "00/81 record == H1 observation", "00/82 within 1 s",
                      "register reply payload == 18 00 00 00", "version reply first byte == 1d"],
            "continue_after_version_reject": self.continue_after_version_reject,
            "version_variant": self.version_variant,
            "back_to_back (B5b: version sent right after register, no wait)": self.back_to_back,
            "camcap (B5c)": ({"frames": [duml.encode(self.camcap_frame(i)).hex() for i in range(CAMCAP_MAX_SENDS)],
                              "dest": "8/1", "interval_s": CAMCAP_INTERVAL_S,
                              "stop_sending_if": "no reply within 1 s, or reply status >= 0xD0"}
                             if self.camcap else False),
            "app_source (register/version only)": self.app_source,
            "listen_s": self.listen_s, "hard_cap_s": HARD_CAP_S, "max_writes": self.max_writes(),
            "min_gap_own_requests_s": MIN_OWN_REQUEST_GAP_S, "min_gap_any_write_s": MIN_ANY_WRITE_GAP_S,
            "never_sent": ["simulator mode", "camera/flight/settings commands", "the DJI Fly start-up burst",
                           "source address 2/0", "retries of our own requests"],
        }


def responder_reply(req: duml.Frame, our_addrs=(PC_HOST,)) -> Optional[duml.Frame]:
    """Fixed reply for the three goggles requests stage B may answer, else None."""
    if req.response or req.ack_type == 0 or req.dst not in our_addrs:
        return None
    if req.cmd == "00/81" and req.src == GOGGLES_IDENT and goggles_record_ok(req.payload) is None:
        return build_81_reply(req)
    if req.cmd == "00/82" and req.src == GOGGLES_IDENT:
        payload = b"\x00"
    elif req.cmd == "00/88" and req.src == GOGGLES_ID and req.payload == APP_HEARTBEAT_REQ:
        payload = APP_HEARTBEAT_RSP
    else:
        return None
    return duml.Frame(src=req.dst, dst=req.src, seq=req.seq, cmd_set=req.cmd_set, cmd_id=req.cmd_id,
                      payload=payload, response=True, ack_type=0)


class VideoScan:
    def __init__(self):
        self.annexb = 0
        self.nal_types: Dict[int, int] = {}
        self.ll_video = 0
        self.max_frame_payload = 0
        self._tail = b""

    def feed(self, data: bytes) -> None:
        buf = self._tail + data
        i = buf.find(ANNEXB_4)
        while i != -1 and i + 4 < len(buf):
            self.annexb += 1
            t = buf[i + 4] & 0x1F
            self.nal_types[t] = self.nal_types.get(t, 0) + 1
            i = buf.find(ANNEXB_4, i + 4)
        self.ll_video += buf.count(LL_VIDEO) - self._tail.count(LL_VIDEO)
        self._tail = buf[-4:]

    def to_json(self) -> Dict[str, Any]:
        return {"annexb_start_codes": self.annexb, "nal_types": self.nal_types,
                "logiclink_video_headers": self.ll_video, "max_duml_payload": self.max_frame_payload}


def run(transport: Transport, plan: Plan, clock: Callable[[], float] = time.monotonic,
        sleep: Callable[[float], None] = time.sleep,
        raw_sink: Optional[Callable[[bytes], None]] = None) -> Result:
    res = Result(status="running")
    splitter = duml.StreamSplitter()
    scan = VideoScan()
    t0 = clock()
    deadline = t0 + HARD_CAP_S
    st = {"last_write": None, "last_own": None, "answered": {}, "phase": "setup",
          "reg_accepted_at": None, "bytes_after_reg": 0}
    hb, reg, ver = plan.own_requests()
    our_addrs = tuple({PC_HOST, APP_SOURCES[plan.app_source]})

    def write(frame: duml.Frame, name: str, own: bool, no_gap: bool = False) -> None:
        if res.usb_writes >= plan.max_writes():
            raise TransportError("write budget exhausted")
        gap = MIN_OWN_REQUEST_GAP_S if own else MIN_ANY_WRITE_GAP_S
        ref = st["last_own"] if own else st["last_write"]
        if ref is not None and not no_gap:
            wait = gap - (clock() - ref)
            if wait > 0:
                sleep(wait)
        if own and st["last_write"] is not None and not no_gap:
            wait = MIN_ANY_WRITE_GAP_S - (clock() - st["last_write"])
            if wait > 0:
                sleep(wait)
        raw = duml.encode(frame)
        try:
            n = transport.write(raw, 1000)
        except Exception as exc:
            raise TransportError(str(exc)) from exc
        res.usb_writes += 1
        res.bytes_written += n
        st["last_write"] = clock()
        if own:
            st["last_own"] = st["last_write"]
            res.exchanges.append({"name": name, "request": frame.summary(), "request_hex": raw.hex(),
                                  "sent_at_s": round(st["last_write"] - t0, 4)})
        else:
            st["answered"][name] = st["answered"].get(name, 0) + 1
        if n != len(raw):
            raise TransportError(f"short write on {name}")

    def handle(f: duml.Frame, auto_answer: bool) -> None:
        k = _key(f)
        res.unsolicited[k] = res.unsolicited.get(k, 0) + 1
        scan.max_frame_payload = max(scan.max_frame_payload, len(f.payload))
        if k not in res.unsolicited_examples:
            res.unsolicited_examples[k] = {"payload_len": len(f.payload),
                                           "payload_ascii_prefix": _printable(f.payload[:40]),
                                           "first_seen_s": round(clock() - t0, 3), "phase": st["phase"]}
            if len(f.payload) <= 64:
                res.unsolicited_examples[k]["payload_hex"] = f.payload.hex()
        if auto_answer:
            rsp = responder_reply(f, our_addrs)
            if rsp is not None and clock() < deadline:
                write(rsp, f"answer {f.cmd}", own=False)

    backlog: List[duml.Frame] = []

    def pump(until: float, want: Optional[Callable[[duml.Frame], bool]], auto_answer: bool):
        while True:
            while backlog:
                f = backlog.pop(0)
                if want is not None and want(f):
                    return f
                handle(f, auto_answer)
            if clock() >= min(until, deadline):
                return None
            try:
                data = transport.read(READ_CHUNK, plan.read_timeout_ms)
            except Exception as exc:
                raise TransportError(str(exc)) from exc
            if not data:
                continue
            res.bytes_read += len(data)
            if st["reg_accepted_at"] is not None:
                st["bytes_after_reg"] += len(data)
            if raw_sink:
                raw_sink(data)
            scan.feed(data)
            backlog.extend(splitter.feed(data))

    def own(frame: duml.Frame, name: str, timeout: float) -> Optional[duml.Frame]:
        write(frame, name, own=True)
        reply = pump(clock() + timeout, lambda f: f.response and f.seq == frame.seq and f.dst == frame.src,
                     auto_answer=st["phase"] != "setup")
        entry = res.exchanges[-1] if res.exchanges[-1]["name"] == name else \
            [e for e in res.exchanges if e["name"] == name][-1]
        if reply is not None:
            entry["reply"] = reply.summary()
            entry["reply_hex"] = duml.encode(reply).hex()
            entry["reply_payload_hex"] = reply.payload.hex()
            if not duml.is_reply_to(reply, frame):
                entry["mismatch"] = True
                return None
        return reply

    def stop(reason: str) -> None:
        res.status, res.stop_reason = "stopped", reason

    try:
        r = own(hb, "heartbeat", 1.0)
        if r is None or duml.reply_status(r) != 0:
            stop("heartbeat_failed")
            return res
        st["phase"] = "identity"
        probe = pump(clock() + 3.0, lambda f: (not f.response and f.cmd == "00/81" and f.src == GOGGLES_IDENT
                                               and f.dst == PC_HOST), auto_answer=False)
        if probe is None or probe.ack_type != 2 or goggles_record_ok(probe.payload) is not None:
            stop("no_valid_00_81")
            return res
        write(build_81_reply(probe), "answer 00/81", own=False)
        p82 = pump(clock() + 1.0, lambda f: (not f.response and f.cmd == "00/82" and f.src == GOGGLES_IDENT),
                   auto_answer=False)
        if p82 is None:
            stop("no_00_82")
            return res
        write(responder_reply(p82), "answer 00/82", own=False)

        st["phase"] = "register"
        if plan.back_to_back:
            write(reg, "register", own=True)
            write(ver, "version", own=True, no_gap=True)
            res.exchanges[-1]["gap_after_register_s"] = round(
                res.exchanges[-1]["sent_at_s"] - res.exchanges[-2]["sent_at_s"], 4)
            replies: Dict[int, duml.Frame] = {}
            until = clock() + 1.0
            while len(replies) < 2:
                f = pump(until, lambda f: f.response and f.seq in (reg.seq, ver.seq) and f.dst == reg.src,
                         auto_answer=True)
                if f is None:
                    break
                replies[f.seq] = f
            for name, req in (("register", reg), ("version", ver)):
                entry = [e for e in res.exchanges if e["name"] == name][-1]
                rr = replies.get(req.seq)
                if rr is not None:
                    entry["reply"] = rr.summary()
                    entry["reply_hex"] = duml.encode(rr).hex()
                    entry["reply_payload_hex"] = rr.payload.hex()
            r = replies.get(reg.seq)
            if r is None or not duml.is_reply_to(r, reg):
                stop("register_no_or_mismatched_reply")
                return res
            if r.payload != REGISTER_ACCEPTED:
                stop(f"register_not_accepted:{r.payload.hex()}")
                return res
            st["reg_accepted_at"] = clock()
            r = replies.get(ver.seq)
            if r is not None and not duml.is_reply_to(r, ver):
                r = None
        else:
            r = own(reg, "register", 1.0)
            if r is None:
                stop("register_no_or_mismatched_reply")
                return res
            if r.payload != REGISTER_ACCEPTED:
                stop(f"register_not_accepted:{r.payload.hex()}")
                return res
            st["reg_accepted_at"] = clock()
            r = own(ver, "version", 1.0)
        version_problem = None
        if r is None:
            version_problem = "version_no_or_mismatched_reply"
        elif not r.payload or r.payload[0] != 0x1D:
            version_problem = f"version_unexpected:{r.payload.hex()}"
        if version_problem and not plan.continue_after_version_reject:
            stop(version_problem)
            return res
        if version_problem:
            [e for e in res.exchanges if e["name"] == "version"][-1]["continued_despite"] = version_problem

        st["phase"] = "listen"
        listen_end = clock() + plan.listen_s
        if plan.camcap:
            first_send = None
            for i in range(CAMCAP_MAX_SENDS):
                if first_send is not None:
                    pump(min(first_send + i * CAMCAP_INTERVAL_S, listen_end), None, auto_answer=True)
                if clock() >= listen_end:
                    break
                fr = plan.camcap_frame(i)
                rr = own(fr, f"camcap_{i}", 1.0)
                entry = [e for e in res.exchanges if e["name"] == f"camcap_{i}"][-1]
                if first_send is None:
                    first_send = t0 + entry["sent_at_s"]
                if rr is None:
                    entry["camcap_stop"] = "no_or_mismatched_reply"
                    break
                if rr.payload and rr.payload[0] >= ERROR_CODES_MIN:
                    entry["camcap_stop"] = f"error_status:{rr.payload[0]:02x}"
                    break
        pump(listen_end, None, auto_answer=True)
        res.status = "completed" if not version_problem else "completed_after_version_reject"
    except TransportError as exc:
        stop(f"transport_error: {exc}")
    finally:
        res.splitter = {"skipped_bytes": splitter.skipped_bytes, "crc_errors": splitter.crc_errors,
                        "pending_bytes": splitter.pending}
        res.duration_s = round(clock() - t0, 3)
        after = st["reg_accepted_at"]
        res.exchanges.append({
            "name": "observation",
            "answered_goggles_requests": st["answered"],
            "video_scan": scan.to_json(),
            "bytes_read_after_registration": st["bytes_after_reg"],
            "seconds_after_registration": None if after is None else round(clock() - after, 3),
            "non_duml_bytes": splitter.skipped_bytes,
        })
    return res
