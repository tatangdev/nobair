# SPDX-License-Identifier: GPL-2.0-or-later
"""Offline LogicLink demultiplexer (mobile-transport framing). Pure; no USB.

Header, as reconciled in docs/research/logiclink-and-registration.md:

    offset 0  u16le  magic 0xCC55        (bytes 55 CC)
    offset 2  u16le  port                (0x574A video, 0x5749 app->goggles DUML,
                                          0x7530 goggles->app DUML)
    offset 4  u32le  payload length      (header excluded)
    offset 8  ...    payload

Older notes (N3) describe offset 4 as u16 length + 00 00. Both readings agree
while length < 65536, which every observed packet satisfies; we read u32 and
count any packet whose upper 16 bits are non-zero.

This framing belongs to the AOA / MFi transports. PC-mode MI04 carries bare
DUML V1 with no LogicLink layer; do not feed MI04 data through this module
expecting video.
"""

from __future__ import annotations

import struct
from dataclasses import dataclass, field
from typing import Dict, FrozenSet, List, Optional

MAGIC = b"\x55\xcc"
HEADER_LEN = 8
PORT_VIDEO = 0x574A
PORT_APP_DUML = 0x5749
PORT_GOGGLES_DUML = 0x7530
KNOWN_PORTS: FrozenSet[int] = frozenset({PORT_VIDEO, PORT_APP_DUML, PORT_GOGGLES_DUML})
DEFAULT_MAX_PAYLOAD = 1 << 20  # 1 MiB hard bound; observed max is 4096
MAX_BUFFER = 4 << 20


@dataclass
class Packet:
    port: int
    payload: bytes


@dataclass
class Stats:
    packets: int = 0
    by_port: Dict[int, int] = field(default_factory=dict)
    skipped_bytes: int = 0
    oversize_headers: int = 0
    wide_length_headers: int = 0  # length >= 65536 (u16 reading would differ)
    buffer_overflows: int = 0


class Demuxer:
    def __init__(self, ports: FrozenSet[int] = KNOWN_PORTS,
                 max_payload: int = DEFAULT_MAX_PAYLOAD, max_buffer: int = MAX_BUFFER):
        if max_payload <= 0 or max_buffer < HEADER_LEN + max_payload:
            raise ValueError("invalid bounds")
        self.ports = ports
        self.max_payload = max_payload
        self.max_buffer = max_buffer
        self.stats = Stats()
        self._buf = bytearray()

    @property
    def pending(self) -> int:
        return len(self._buf)

    def _header_at(self, i: int) -> Optional[int]:
        """Return payload length if a plausible header starts at i, else None."""
        if self._buf[i:i + 2] != MAGIC:
            return None
        port = struct.unpack_from("<H", self._buf, i + 2)[0]
        if port not in self.ports:
            return None
        return struct.unpack_from("<I", self._buf, i + 4)[0]

    def feed(self, data: bytes) -> List[Packet]:
        self._buf += data
        out: List[Packet] = []
        while len(self._buf) >= HEADER_LEN:
            length = self._header_at(0)
            if length is None:
                nxt = self._buf.find(MAGIC, 1)
                drop = len(self._buf) - 1 if nxt == -1 else nxt
                if nxt == -1 and self._buf[-1:] != MAGIC[:1]:
                    drop = len(self._buf)
                del self._buf[:drop]
                self.stats.skipped_bytes += drop
                continue
            if length > self.max_payload:
                self.stats.oversize_headers += 1
                del self._buf[:2]
                self.stats.skipped_bytes += 2
                continue
            if HEADER_LEN + length > len(self._buf):
                break  # wait for the rest
            port = struct.unpack_from("<H", self._buf, 2)[0]
            if length >= 0x10000:
                self.stats.wide_length_headers += 1
            payload = bytes(self._buf[HEADER_LEN:HEADER_LEN + length])
            del self._buf[:HEADER_LEN + length]
            out.append(Packet(port, payload))
            self.stats.packets += 1
            self.stats.by_port[port] = self.stats.by_port.get(port, 0) + 1
        if len(self._buf) > self.max_buffer:
            self.stats.buffer_overflows += 1
            self.stats.skipped_bytes += len(self._buf)
            self._buf.clear()
        return out

    def finish(self) -> int:
        """Signal EOF. Returns (and discards) the number of incomplete bytes."""
        left = len(self._buf)
        self.stats.skipped_bytes += left
        self._buf.clear()
        return left


def encode(port: int, payload: bytes) -> bytes:
    """Build a frame (for tests and fixtures only)."""
    return MAGIC + struct.pack("<HI", port, len(payload)) + payload
