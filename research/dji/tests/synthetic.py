# SPDX-License-Identifier: GPL-2.0-or-later
"""Synthetic USB descriptor builders for offline tests.

The layout mirrors the *publicly documented* Goggles 2 PC-mode interface map
(goggles-bridge docs, o3-usb-decoder lsusb notes): MI00 RNDIS control, MI01 CDC
data, MI02 mass storage, MI03-MI07 vendor ff/43/01 bulk pairs. Bytes are built
here from that description; they are not captured from any device and are not
copied from upstream fixtures. Synthetic data proves nothing about hardware.
"""

from __future__ import annotations

import struct
from typing import Iterable, List, Sequence, Tuple

EndpointSpec = Tuple[int, int, int, int]  # address, attributes, max packet, interval
InterfaceSpec = Tuple[int, int, Tuple[int, int, int], Sequence[EndpointSpec]]

BULK, INTERRUPT = 0x02, 0x03


def endpoint(address: int, attributes: int, mps: int, interval: int = 0) -> bytes:
    return struct.pack("<BBBBHB", 7, 0x05, address, attributes, mps, interval)


def interface(number: int, alt: int, cls: Tuple[int, int, int], n_ep: int) -> bytes:
    return struct.pack("<BBBBBBBBB", 9, 0x04, number, alt, n_ep, cls[0], cls[1], cls[2], 0)


def configuration(interfaces: Iterable[InterfaceSpec], extra: bytes = b"", value: int = 1,
                  declared_interfaces: int = -1) -> bytes:
    body = bytearray(extra)
    numbers = set()
    for number, alt, cls, eps in interfaces:
        numbers.add(number)
        body += interface(number, alt, cls, len(eps))
        for ep in eps:
            body += endpoint(*ep)
    count = len(numbers) if declared_interfaces < 0 else declared_interfaces
    total = 9 + len(body)
    return struct.pack("<BBHBBBBB", 9, 0x02, total, count, value, 0, 0x80, 0xFA) + bytes(body)


def g2_pc_mode_interfaces() -> List[InterfaceSpec]:
    vendor = (0xFF, 0x43, 0x01)
    return [
        (0, 0, (0xE0, 0x01, 0x03), [(0x82, INTERRUPT, 8, 9)]),
        (1, 0, (0x0A, 0x00, 0x00), [(0x81, BULK, 512, 0), (0x01, BULK, 512, 0)]),
        (2, 0, (0x08, 0x06, 0x50), [(0x83, BULK, 512, 0), (0x02, BULK, 512, 1)]),
        (3, 0, vendor, [(0x03, BULK, 512, 0), (0x84, BULK, 512, 0)]),
        (4, 0, vendor, [(0x04, BULK, 512, 0), (0x85, BULK, 512, 0)]),
        (5, 0, vendor, [(0x05, BULK, 512, 0), (0x86, BULK, 512, 0)]),
        (6, 0, vendor, [(0x06, BULK, 512, 0), (0x87, BULK, 512, 0)]),
        (7, 0, vendor, [(0x07, BULK, 512, 0), (0x88, BULK, 512, 0)]),
    ]


def g2_pc_mode_config() -> bytes:
    # A class-specific (0x24) descriptor after MI00 exercises the skip path.
    return configuration(g2_pc_mode_interfaces())


def fixture_device(vid="2ca3", pid="0020", bus=1, address=5, config_hex=None):
    return {
        "vendor_id": vid,
        "product_id": pid,
        "bus": bus,
        "address": address,
        "port_path": [1],
        "speed": "high",
        "configurations_hex": [config_hex if config_hex is not None else g2_pc_mode_config().hex()],
    }
