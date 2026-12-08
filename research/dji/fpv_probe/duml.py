# SPDX-License-Identifier: GPL-2.0-or-later
"""DUML V1 frame codec and stream splitter. Pure; no USB.

Layout (goggles-bridge docs/research/MOBILE_PROTOCOL.md:27-45, third-eye
PROTOCOL.md 6.1; both agree):

    0     u8     0x55
    1-2   u16le  bits 0-9 total length, bits 10-15 version (1)
    3     u8     CRC8 over bytes 0..2   (reflected poly 0x8C, init 0x77)
    4     u8     source       type | index << 5
    5     u8     destination  type | index << 5
    6-7   u16le  sequence
    8     u8     bit 7 response, bits 5-6 ack type, bits 0-2 encryption (0)
    9     u8     cmd set
    10    u8     cmd id
    11..  payload
    -2    u16le  CRC16 over all preceding bytes (reflected poly 0x8408, init 0x3692)

Implemented here from the documented parameters, not copied from upstream code.
"""

from __future__ import annotations

import struct
from dataclasses import dataclass
from typing import List, Optional, Tuple

SOF = 0x55
VERSION = 1
OVERHEAD = 13
MAX_FRAME = 0x3FF  # 10-bit length field


class DumlError(ValueError):
    pass


def crc8(data: bytes, init: int = 0x77) -> int:
    crc = init
    for b in data:
        crc ^= b
        for _ in range(8):
            crc = (crc >> 1) ^ 0x8C if crc & 1 else crc >> 1
    return crc


def crc16(data: bytes, init: int = 0x3692) -> int:
    crc = init
    for b in data:
        crc ^= b
        for _ in range(8):
            crc = (crc >> 1) ^ 0x8408 if crc & 1 else crc >> 1
    return crc


def addr(device_type: int, index: int) -> int:
    if not (0 <= device_type < 32 and 0 <= index < 8):
        raise DumlError("address out of range")
    return device_type | (index << 5)


def split_addr(value: int) -> Tuple[int, int]:
    return value & 0x1F, value >> 5


def fmt_addr(value: int) -> str:
    t, i = split_addr(value)
    return f"{t}/{i}"


@dataclass(frozen=True)
class Frame:
    src: int
    dst: int
    seq: int
    cmd_set: int
    cmd_id: int
    payload: bytes = b""
    response: bool = False
    ack_type: int = 0

    @property
    def cmd(self) -> str:
        return f"{self.cmd_set:02x}/{self.cmd_id:02x}"

    def summary(self) -> dict:
        return {"src": fmt_addr(self.src), "dst": fmt_addr(self.dst), "seq": self.seq,
                "cmd": self.cmd, "response": self.response, "ack_type": self.ack_type,
                "payload_len": len(self.payload)}


def encode(frame: Frame) -> bytes:
    length = OVERHEAD + len(frame.payload)
    if length > MAX_FRAME:
        raise DumlError(f"frame length {length} exceeds {MAX_FRAME}")
    if not 0 <= frame.ack_type <= 3:
        raise DumlError("ack_type must be 0..3")
    if not 0 <= frame.seq <= 0xFFFF:
        raise DumlError("seq out of range")
    head = bytes([SOF]) + struct.pack("<H", length | (VERSION << 10))
    head += bytes([crc8(head)])
    flags = (0x80 if frame.response else 0) | (frame.ack_type << 5)
    body = head + bytes([frame.src, frame.dst]) + struct.pack("<H", frame.seq) + \
        bytes([flags, frame.cmd_set, frame.cmd_id]) + frame.payload
    return body + struct.pack("<H", crc16(body))


def decode(data: bytes) -> Frame:
    """Decode exactly one complete frame, verifying both CRCs."""
    if len(data) < OVERHEAD or data[0] != SOF:
        raise DumlError("not a DUML frame")
    word = struct.unpack_from("<H", data, 1)[0]
    length, version = word & 0x3FF, word >> 10
    if version != VERSION:
        raise DumlError(f"unsupported version {version}")
    if length != len(data):
        raise DumlError(f"length field {length} != {len(data)} bytes")
    if crc8(data[:3]) != data[3]:
        raise DumlError("header CRC8 mismatch")
    if crc16(data[:-2]) != struct.unpack_from("<H", data, length - 2)[0]:
        raise DumlError("CRC16 mismatch")
    flags = data[8]
    if flags & 0x07:
        raise DumlError("encrypted frames not supported")
    return Frame(src=data[4], dst=data[5], seq=struct.unpack_from("<H", data, 6)[0],
                 cmd_set=data[9], cmd_id=data[10], payload=bytes(data[11:length - 2]),
                 response=bool(flags & 0x80), ack_type=(flags >> 5) & 0x03)


class StreamSplitter:
    """Recover DUML V1 frames from a bulk IN byte stream (split/coalesced reads)."""

    def __init__(self, max_buffer: int = 64 * 1024):
        self._buf = bytearray()
        self.max_buffer = max_buffer
        self.skipped_bytes = 0
        self.crc_errors = 0

    def feed(self, data: bytes) -> List[Frame]:
        self._buf += data
        out: List[Frame] = []
        while True:
            start = self._buf.find(bytes([SOF]))
            if start == -1:
                self.skipped_bytes += len(self._buf)
                self._buf.clear()
                break
            if start:
                self.skipped_bytes += start
                del self._buf[:start]
            if len(self._buf) < 4:
                break
            word = struct.unpack_from("<H", self._buf, 1)[0]
            length = word & 0x3FF
            if (word >> 10) != VERSION or length < OVERHEAD or crc8(self._buf[:3]) != self._buf[3]:
                self.skipped_bytes += 1
                del self._buf[:1]
                continue
            if len(self._buf) < length:
                break
            raw = bytes(self._buf[:length])
            try:
                out.append(decode(raw))
                del self._buf[:length]
            except DumlError:
                self.crc_errors += 1
                self.skipped_bytes += 1
                del self._buf[:1]
        if len(self._buf) > self.max_buffer:
            self.skipped_bytes += len(self._buf)
            self._buf.clear()
        return out

    @property
    def pending(self) -> int:
        return len(self._buf)


def is_reply_to(reply: Frame, request: Frame) -> bool:
    return (reply.response and reply.seq == request.seq and reply.src == request.dst
            and reply.dst == request.src and reply.cmd_set == request.cmd_set
            and reply.cmd_id == request.cmd_id)


def reply_status(reply: Frame) -> Optional[int]:
    return reply.payload[0] if reply.payload else None
