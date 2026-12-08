# SPDX-License-Identifier: GPL-2.0-or-later
"""Pure RNDIS / Ethernet / IPv4-UDP / DJI live-view session codec (R1). No USB here.

Written for this project from public documentation:
- Microsoft RNDIS message layouts (learn.microsoft.com, "Remote NDIS" messages).
- Evols/dji-goggles-bridge PROTOCOL.md @ 72c5f1d (CC-BY-4.0, Evols), which documents
  the Goggles 3 USB RNDIS transport and the DJI UDP live-view session. The 38-byte
  handshake parameter block below is reproduced from that document/source as data,
  with attribution. No Evols code is copied; structure and naming are our own.

Validated by Evols only on DJI Goggles 3. Nothing here is known to work on Goggles 2.
"""

from __future__ import annotations

import socket
import struct
from dataclasses import dataclass, field
from functools import reduce
from operator import xor
from typing import Dict, List, Optional, Tuple

# ---------------------------------------------------------------- RNDIS
PACKET_MSG = 0x00000001
INITIALIZE_MSG = 0x00000002
HALT_MSG = 0x00000003
QUERY_MSG = 0x00000004
SET_MSG = 0x00000005
INDICATE_STATUS_MSG = 0x00000007
KEEPALIVE_MSG = 0x00000008
COMPLETION_BIT = 0x80000000

OID_GEN_MAXIMUM_FRAME_SIZE = 0x00010106
OID_GEN_CURRENT_PACKET_FILTER = 0x0001010E
OID_802_3_CURRENT_ADDRESS = 0x01010102
PACKET_FILTER_DIRECTED_BROADCAST = 0x00000009

PACKET_HEADER_LEN = 44
MAX_TRANSFER = 65536
MAX_RESPONSE = 4096


class RndisError(RuntimeError):
    pass


def build_initialize(request_id: int, max_transfer: int = MAX_TRANSFER) -> bytes:
    return struct.pack("<IIIIII", INITIALIZE_MSG, 24, request_id, 1, 0, max_transfer)


def build_query(request_id: int, oid: int) -> bytes:
    # InformationBufferLength 0, offset 20 (relative to RequestId), DeviceVcHandle 0.
    return struct.pack("<IIIIIII", QUERY_MSG, 28, request_id, oid, 0, 20, 0)


def build_set_u32(request_id: int, oid: int, value: int) -> bytes:
    return struct.pack("<IIIIIIII", SET_MSG, 32, request_id, oid, 4, 20, 0, value)


def build_keepalive(request_id: int) -> bytes:
    return struct.pack("<III", KEEPALIVE_MSG, 12, request_id)


def build_halt(request_id: int) -> bytes:
    return struct.pack("<III", HALT_MSG, 12, request_id)


@dataclass
class Completion:
    kind: int
    request_id: int
    status: int
    raw: bytes


def parse_control_response(data: bytes) -> Optional[Completion]:
    """Parse a GET_ENCAPSULATED_RESPONSE buffer. Returns None for status indications/empty."""
    if len(data) < 8:
        return None
    kind, length = struct.unpack_from("<II", data)
    if length < 8 or length > len(data) or length > MAX_RESPONSE:
        raise RndisError(f"invalid RNDIS response length {length} (buffer {len(data)})")
    data = data[:length]
    if kind == INDICATE_STATUS_MSG:
        return None
    if not kind & COMPLETION_BIT or length < 16:
        raise RndisError(f"unexpected RNDIS message 0x{kind:08x}")
    request_id, status = struct.unpack_from("<II", data, 8)
    return Completion(kind, request_id, status, bytes(data))


def query_payload(c: Completion) -> bytes:
    if c.kind != QUERY_MSG | COMPLETION_BIT or len(c.raw) < 24:
        raise RndisError("not a query completion")
    size, offset = struct.unpack_from("<II", c.raw, 16)
    start = 8 + offset
    if start < 24 or start + size > len(c.raw):
        raise RndisError("invalid query completion bounds")
    return c.raw[start:start + size]


def wrap_packet(frame: bytes) -> bytes:
    return struct.pack("<IIIIIIIIIII", PACKET_MSG, PACKET_HEADER_LEN + len(frame), 36, len(frame),
                       0, 0, 0, 0, 0, 0, 0) + frame


def unwrap_packets(transfer: bytes, max_packet: int = 512) -> List[bytes]:
    """Split one bulk IN transfer into Ethernet frames, with strict bounds.

    One extra termination byte after a message ending on a USB packet boundary
    is tolerated (observed on Goggles 3 per Evols PROTOCOL.md).
    """
    frames: List[bytes] = []
    off = 0
    while off < len(transfer):
        remaining = len(transfer) - off
        if remaining == 1 and off % max_packet == 0:
            break  # termination byte
        if remaining < PACKET_HEADER_LEN:
            raise RndisError(f"truncated RNDIS packet header ({remaining} bytes)")
        kind, length, data_off, data_len = struct.unpack_from("<IIII", transfer, off)
        if kind != PACKET_MSG:
            raise RndisError(f"unexpected RNDIS data message 0x{kind:08x}")
        if length < PACKET_HEADER_LEN or length > remaining:
            raise RndisError("invalid RNDIS MessageLength")
        start = off + 8 + data_off
        if data_off < 36 or start + data_len > off + length:
            raise RndisError("invalid RNDIS data bounds")
        frames.append(bytes(transfer[start:start + data_len]))
        off += length
    return frames


# ---------------------------------------------------------------- Ethernet / ARP / IPv4 / UDP
ETH_ARP = 0x0806
ETH_IPV4 = 0x0800
BROADCAST = b"\xff" * 6


def ip(s: str) -> bytes:
    return socket.inet_aton(s)


def ipv4_checksum(header: bytes) -> int:
    if len(header) % 2:
        header += b"\0"
    total = sum(struct.unpack(f"!{len(header) // 2}H", header))
    while total >> 16:
        total = (total & 0xFFFF) + (total >> 16)
    return (~total) & 0xFFFF


def ethernet(dst: bytes, src: bytes, ethertype: int, body: bytes) -> bytes:
    return dst + src + struct.pack("!H", ethertype) + body


def arp(op: int, sha: bytes, spa: bytes, tha: bytes, tpa: bytes) -> bytes:
    return struct.pack("!HHBBH", 1, ETH_IPV4, 6, 4, op) + sha + spa + tha + tpa


def ipv4_udp(src_ip: bytes, dst_ip: bytes, sport: int, dport: int, payload: bytes, ident: int) -> bytes:
    udp_len = 8 + len(payload)
    total = 20 + udp_len
    if total > 1500:
        raise ValueError("datagram exceeds MTU 1500")
    hdr = struct.pack("!BBHHHBBH4s4s", 0x45, 0, total, ident & 0xFFFF, 0x4000, 64, 17, 0, src_ip, dst_ip)
    hdr = hdr[:10] + struct.pack("!H", ipv4_checksum(hdr)) + hdr[12:]
    udp = struct.pack("!HHHH", sport, dport, udp_len, 0) + payload  # UDP checksum optional (0)
    return hdr + udp


@dataclass
class EthFrame:
    dst: bytes
    src: bytes
    ethertype: int
    body: bytes


def parse_ethernet(frame: bytes) -> EthFrame:
    if len(frame) < 14:
        raise ValueError("short Ethernet frame")
    return EthFrame(frame[:6], frame[6:12], struct.unpack_from("!H", frame, 12)[0], frame[14:])


@dataclass
class ArpPacket:
    op: int
    sha: bytes
    spa: bytes
    tha: bytes
    tpa: bytes


def parse_arp(body: bytes) -> ArpPacket:
    if len(body) < 28:
        raise ValueError("short ARP")
    htype, ptype, hlen, plen, op = struct.unpack_from("!HHBBH", body)
    if (htype, ptype, hlen, plen) != (1, ETH_IPV4, 6, 4):
        raise ValueError("not Ethernet/IPv4 ARP")
    return ArpPacket(op, body[8:14], body[14:18], body[18:24], body[24:28])


@dataclass
class Ipv4Packet:
    src: bytes
    dst: bytes
    proto: int
    payload: bytes
    fragmented: bool


def parse_ipv4(body: bytes) -> Ipv4Packet:
    if len(body) < 20 or body[0] >> 4 != 4:
        raise ValueError("not IPv4")
    ihl = (body[0] & 0x0F) * 4
    total = struct.unpack_from("!H", body, 2)[0]
    if ihl < 20 or total < ihl or total > len(body):
        raise ValueError("invalid IPv4 lengths")
    if ipv4_checksum(body[:ihl]) != 0:
        raise ValueError("IPv4 header checksum mismatch")
    flags_frag = struct.unpack_from("!H", body, 6)[0]
    fragmented = bool(flags_frag & 0x2000) or bool(flags_frag & 0x1FFF)
    return Ipv4Packet(body[12:16], body[16:20], body[9], body[ihl:total], fragmented)


def parse_udp(payload: bytes) -> Tuple[int, int, bytes]:
    if len(payload) < 8:
        raise ValueError("short UDP")
    sport, dport, length, _ = struct.unpack_from("!HHHH", payload)
    if length < 8 or length > len(payload):
        raise ValueError("invalid UDP length")
    return sport, dport, payload[8:length]


def is_icmp_port_unreachable(pkt: Ipv4Packet) -> bool:
    return pkt.proto == 1 and len(pkt.payload) >= 2 and pkt.payload[0] == 3 and pkt.payload[1] == 3


# ---------------------------------------------------------------- DJI live-view session
SEQ_MASK = 0xFFF8
SEQ_STEP = 8
# Opaque handshake parameters, reproduced as data from Evols PROTOCOL.md "Handshake (type 0)"
# (CC-BY-4.0). Meanings unknown; not to be modified.
HANDSHAKE_PARAMETERS = bytes.fromhex(
    "64 00 64 00 c0 05 14 00 00 64 00 00 01 90 01 c0 05 14 "
    "00 00 64 00 14 00 64 00 c0 05 14 00 00 64 00 01 01 04 01 02")
assert len(HANDSHAKE_PARAMETERS) == 38


class SessionError(ValueError):
    pass


def dji_packet(session: int, kind: int, payload: bytes, sequence: int = 0) -> bytes:
    length = 8 + len(payload)
    if length > 0x7FFF:
        raise SessionError("payload too long")
    head = struct.pack("<HHHB", length | 0x8000, session & 0xFFFF, sequence & 0xFFFF, kind)
    return head + bytes([reduce(xor, head)]) + payload


@dataclass
class DjiPacket:
    session: int
    sequence: int
    kind: int
    payload: bytes


def parse_dji(data: bytes, session: int) -> DjiPacket:
    if len(data) < 8:
        raise SessionError("truncated header")
    length, sess, seq, kind, chk = struct.unpack_from("<HHHBB", data)
    if not length & 0x8000 or (length & 0x7FFF) != len(data):
        raise SessionError("length mismatch")
    if sess != session:
        raise SessionError("other session")
    if chk != reduce(xor, data[:7]):
        raise SessionError("header XOR mismatch")
    if kind in (2, 3) and len(data) < 20:
        raise SessionError("truncated video/control")
    if kind == 1 and len(data) < 24:
        raise SessionError("truncated state")
    return DjiPacket(sess, seq, kind, data[8:])


def build_handshake(session: int, seed: int) -> bytes:
    return dji_packet(session, 0, struct.pack("<H", seed & SEQ_MASK) + HANDSHAKE_PARAMETERS)


def _distance(new: int, old: int) -> int:
    return (new - old) & 0xFFFF


def _ahead(new: int, old: int) -> bool:
    return 0 < _distance(new, old) < 0x8000


class ReceiveWindow:
    """Contiguous-receipt window per Evols PROTOCOL.md 'Receive windows and ACKs'."""

    def __init__(self, seed: int):
        self.start = self.end = seed & SEQ_MASK
        self.received: set = set()

    def advance_sender(self, sender_start: int) -> None:
        sender_start &= SEQ_MASK
        if _ahead(sender_start, self.start):
            self.start = sender_start
            self.received = {s for s in self.received if _ahead(s, self.start)}
            if _ahead(self.start, self.end):
                self.end = self.start
            self._contiguous()

    def _contiguous(self) -> None:
        while True:
            nxt = (self.start + SEQ_STEP) & 0xFFFF
            if nxt not in self.received:
                return
            self.received.discard(nxt)
            self.start = nxt

    def observe(self, sequence: int, sender_start: int) -> None:
        self.advance_sender(sender_start)
        sequence &= SEQ_MASK
        if not _ahead(sequence, self.start):
            return
        self.received.add(sequence)
        if _ahead(sequence, self.end):
            self.end = sequence
        self._contiguous()

    def encode(self, max_missing: int = 128) -> bytes:
        missing = []
        for step in range(SEQ_STEP, _distance(self.end, self.start) + 1, SEQ_STEP):
            s = (self.start + step) & 0xFFFF
            if s not in self.received:
                missing.append(s)
                if len(missing) == max_missing:
                    break
        return struct.pack("<HHH", self.start, self.end, len(missing)) + b"".join(
            struct.pack("<H", s) for s in missing)


def build_ack(session: int, kind: int, video: ReceiveWindow, control: ReceiveWindow, seed: int) -> bytes:
    if kind not in (4, 6):
        raise SessionError("ACK kind must be 4 or 6")
    no_commands = struct.pack("<HHHHH", seed & SEQ_MASK, seed & SEQ_MASK, 0, 0, 0)
    return dji_packet(session, kind, video.encode() + control.encode() + no_commands)


@dataclass(frozen=True)
class VideoFragment:
    sequence: int
    sender_start: int
    unit_id: int
    part: int
    count: int
    data: bytes

    @property
    def generation(self) -> int:
        return ((self.sequence & SEQ_MASK) - self.part * SEQ_STEP) & 0xFFFF


def parse_video(pkt: DjiPacket) -> VideoFragment:
    p = pkt.payload
    if pkt.kind != 2 or len(p) < 12:
        raise SessionError("not a video fragment")
    count = p[9] & 0x7F
    part = ((p[10] & 0x1F) << 1) | (p[9] >> 7)
    if not 1 <= count <= 64 or part >= count:
        raise SessionError("invalid fragment count/index")
    return VideoFragment(pkt.sequence, struct.unpack_from("<H", p)[0], p[8], part, count, p[12:])


@dataclass
class _Partial:
    count: int
    created: float
    parts: Dict[int, bytes] = field(default_factory=dict)


class Reassembler:
    """Join complete units; never pad missing parts; drop stale partials (0.5 s)."""

    def __init__(self, expiry: float = 0.5, max_pending: int = 32):
        self.expiry, self.max_pending = expiry, max_pending
        self.pending: Dict[int, _Partial] = {}
        self.completed = 0
        self.dropped = 0

    def add(self, frag: VideoFragment, now: float) -> Optional[bytes]:
        key = frag.generation
        unit = self.pending.get(key)
        if unit is None:
            if len(self.pending) >= self.max_pending:
                oldest = min(self.pending, key=lambda k: self.pending[k].created)
                del self.pending[oldest]
                self.dropped += 1
            unit = self.pending[key] = _Partial(frag.count, now)
        if unit.count != frag.count:
            raise SessionError("inconsistent part count")
        unit.parts.setdefault(frag.part, frag.data)
        if len(unit.parts) == unit.count:
            del self.pending[key]
            self.completed += 1
            return b"".join(unit.parts[i] for i in range(unit.count))
        return None

    def expire(self, now: float) -> None:
        for k in [k for k, u in self.pending.items() if now - u.created > self.expiry]:
            del self.pending[k]
            self.dropped += 1
