# SPDX-License-Identifier: GPL-2.0-or-later
"""Bounded, pure-Python USB descriptor model and raw configuration parser.

Everything here works on plain data. No USB access happens in this module.
"""

from __future__ import annotations

import struct
from dataclasses import dataclass, field
from typing import Any, Dict, List, Optional

# Hard bounds. Real devices sit far below these; anything above is treated as
# corrupt input rather than trusted.
MAX_CONFIG_TOTAL_LENGTH = 4096
MAX_CONFIGURATIONS = 8
MAX_INTERFACES = 32
MAX_ENDPOINTS_PER_INTERFACE = 30  # USB allows 15 IN + 15 OUT
MAX_PACKET_SIZE_LIMIT = 1024  # wMaxPacketSize low 11 bits, high-speed/full-speed

TRANSFER_TYPES = ("control", "isochronous", "bulk", "interrupt")

DESC_CONFIGURATION = 0x02
DESC_INTERFACE = 0x04
DESC_ENDPOINT = 0x05
DESC_IAD = 0x0B


class DescriptorError(ValueError):
    """Raised when descriptor data is malformed or exceeds bounds."""


@dataclass
class Endpoint:
    address: int
    attributes: int
    max_packet_size: int
    interval: int

    @property
    def direction(self) -> str:
        return "in" if self.address & 0x80 else "out"

    @property
    def transfer_type(self) -> str:
        return TRANSFER_TYPES[self.attributes & 0x03]

    def to_json(self) -> Dict[str, Any]:
        return {
            "address": f"0x{self.address:02x}",
            "direction": self.direction,
            "transfer_type": self.transfer_type,
            "max_packet_size": self.max_packet_size,
            "interval": self.interval,
        }


@dataclass
class Interface:
    number: int
    alternate: int
    interface_class: int
    subclass: int
    protocol: int
    endpoints: List[Endpoint] = field(default_factory=list)

    @property
    def class_triple(self) -> str:
        return f"{self.interface_class:02x}/{self.subclass:02x}/{self.protocol:02x}"

    def to_json(self) -> Dict[str, Any]:
        return {
            "number": self.number,
            "name": f"MI{self.number:02d}",
            "alternate": self.alternate,
            "class": self.class_triple,
            "class_hint": class_hint(self.interface_class, self.subclass, self.protocol),
            "endpoints": [e.to_json() for e in self.endpoints],
        }


@dataclass
class Configuration:
    value: int
    attributes: int
    max_power_ma: int
    interfaces: List[Interface] = field(default_factory=list)

    def to_json(self) -> Dict[str, Any]:
        return {
            "value": self.value,
            "attributes": f"0x{self.attributes:02x}",
            "max_power_ma": self.max_power_ma,
            "interface_count": len({i.number for i in self.interfaces}),
            "interfaces": [i.to_json() for i in self.interfaces],
        }


@dataclass
class Device:
    """A device as seen through cached descriptors only.

    String descriptors (manufacturer/product/serial) are intentionally absent:
    reading them requires opening the device and issuing control transfers.
    """

    vendor_id: int
    product_id: int
    bus: Optional[int] = None
    address: Optional[int] = None
    port_path: Optional[List[int]] = None
    speed: Optional[str] = None
    bcd_usb: Optional[int] = None
    bcd_device: Optional[int] = None
    device_class: Optional[int] = None
    configurations: List[Configuration] = field(default_factory=list)
    notes: List[str] = field(default_factory=list)

    @property
    def vid_pid(self) -> str:
        return f"{self.vendor_id:04x}:{self.product_id:04x}"

    def to_json(self) -> Dict[str, Any]:
        return {
            "vid_pid": self.vid_pid,
            "bus": self.bus,
            "address": self.address,
            "port_path": self.port_path,
            "speed": self.speed,
            "bcd_usb": _bcd(self.bcd_usb),
            "bcd_device": _bcd(self.bcd_device),
            "device_class": None if self.device_class is None else f"0x{self.device_class:02x}",
            "configurations": [c.to_json() for c in self.configurations],
            "notes": list(self.notes),
        }


def _bcd(value: Optional[int]) -> Optional[str]:
    if value is None:
        return None
    return f"{(value >> 8) & 0xFF:x}.{value & 0xFF:02x}"


def class_hint(cls: int, sub: int, proto: int) -> str:
    """Generic, spec-level class names. Not a claim about DJI semantics."""
    known = {
        (0xE0, 0x01, 0x03): "wireless controller / RNDIS control",
        (0x0A, 0x00, 0x00): "CDC data",
        (0x08, 0x06, 0x50): "mass storage (SCSI, bulk-only)",
        (0x02, 0x0D, 0x00): "CDC NCM control",
        (0x02, 0x06, 0x00): "CDC ECM control",
        (0xFF, 0x42, 0x01): "vendor-specific (Android ADB-style triple)",
        (0xFF, 0x43, 0x01): "vendor-specific ff/43/01",
    }
    if (cls, sub, proto) in known:
        return known[(cls, sub, proto)]
    if cls == 0xFF:
        return "vendor-specific"
    return "other"


def validate_endpoint_fields(address: int, attributes: int, max_packet_size: int, interval: int) -> None:
    if not 0 <= address <= 0xFF or (address & 0x70):
        raise DescriptorError(f"invalid endpoint address 0x{address:x}")
    if (address & 0x0F) == 0:
        raise DescriptorError("endpoint 0 must not appear in an interface")
    if not 0 <= attributes <= 0xFF:
        raise DescriptorError("invalid endpoint attributes")
    # Low 11 bits are the size; bits 11-12 are high-bandwidth multipliers.
    if not 0 <= (max_packet_size & 0x7FF) <= MAX_PACKET_SIZE_LIMIT:
        raise DescriptorError(f"invalid wMaxPacketSize {max_packet_size}")
    if not 0 <= interval <= 0xFF:
        raise DescriptorError("invalid bInterval")


def validate_device(device: Device) -> None:
    """Apply sanity bounds to a device built by any backend."""
    if not (0 <= device.vendor_id <= 0xFFFF and 0 <= device.product_id <= 0xFFFF):
        raise DescriptorError("VID/PID out of range")
    if len(device.configurations) > MAX_CONFIGURATIONS:
        raise DescriptorError("too many configurations")
    for cfg in device.configurations:
        if len(cfg.interfaces) > MAX_INTERFACES:
            raise DescriptorError("too many interfaces")
        for intf in cfg.interfaces:
            if len(intf.endpoints) > MAX_ENDPOINTS_PER_INTERFACE:
                raise DescriptorError(f"too many endpoints on interface {intf.number}")
            for ep in intf.endpoints:
                validate_endpoint_fields(ep.address, ep.attributes, ep.max_packet_size, ep.interval)


def parse_configuration(data: bytes) -> Configuration:
    """Parse a raw configuration descriptor blob with strict bounds checks."""
    if not isinstance(data, (bytes, bytearray)):
        raise DescriptorError("configuration data must be bytes")
    if len(data) < 9:
        raise DescriptorError("configuration descriptor shorter than 9 bytes")
    if data[0] < 9 or data[1] != DESC_CONFIGURATION:
        raise DescriptorError("missing configuration descriptor header")
    total = struct.unpack_from("<H", data, 2)[0]
    if total > MAX_CONFIG_TOTAL_LENGTH:
        raise DescriptorError(f"wTotalLength {total} exceeds bound")
    if total != len(data):
        raise DescriptorError(f"wTotalLength {total} does not match {len(data)} bytes supplied")
    declared_interfaces = data[4]
    if declared_interfaces > MAX_INTERFACES:
        raise DescriptorError("bNumInterfaces exceeds bound")
    cfg = Configuration(value=data[5], attributes=data[7], max_power_ma=data[8] * 2)

    offset = data[0]
    current: Optional[Interface] = None
    while offset < total:
        if offset + 2 > total:
            raise DescriptorError(f"truncated descriptor header at offset {offset}")
        length, kind = data[offset], data[offset + 1]
        if length < 2 or offset + length > total:
            raise DescriptorError(f"invalid descriptor length {length} at offset {offset}")
        item = data[offset:offset + length]
        if kind == DESC_INTERFACE:
            if length < 9:
                raise DescriptorError("truncated interface descriptor")
            current = Interface(number=item[2], alternate=item[3], interface_class=item[5],
                                subclass=item[6], protocol=item[7])
            if len(cfg.interfaces) >= MAX_INTERFACES:
                raise DescriptorError("too many interface descriptors")
            cfg.interfaces.append(current)
        elif kind == DESC_ENDPOINT:
            if length < 7:
                raise DescriptorError("truncated endpoint descriptor")
            if current is None:
                raise DescriptorError("endpoint descriptor before any interface")
            if len(current.endpoints) >= MAX_ENDPOINTS_PER_INTERFACE:
                raise DescriptorError("too many endpoints")
            mps = struct.unpack_from("<H", item, 4)[0]
            validate_endpoint_fields(item[2], item[3], mps, item[6])
            current.endpoints.append(Endpoint(address=item[2], attributes=item[3],
                                              max_packet_size=mps, interval=item[6]))
        elif kind == DESC_CONFIGURATION:
            raise DescriptorError("nested configuration descriptor")
        # Class-specific, IAD and unknown descriptors are skipped by length.
        offset += length

    distinct = len({i.number for i in cfg.interfaces})
    if distinct != declared_interfaces:
        raise DescriptorError(
            f"bNumInterfaces {declared_interfaces} but {distinct} distinct interfaces found")
    return cfg


def device_from_json(obj: Dict[str, Any]) -> Device:
    """Build a Device from fixture JSON (see tests and fixtures/README)."""
    try:
        vid = int(str(obj["vendor_id"]), 16)
        pid = int(str(obj["product_id"]), 16)
    except (KeyError, ValueError) as exc:
        raise DescriptorError(f"fixture needs hex vendor_id/product_id: {exc}") from exc
    dev = Device(vendor_id=vid, product_id=pid, bus=obj.get("bus"), address=obj.get("address"),
                 port_path=obj.get("port_path"), speed=obj.get("speed"))
    for blob in obj.get("configurations_hex", []):
        try:
            raw = bytes.fromhex(blob)
        except ValueError as exc:
            raise DescriptorError(f"invalid configuration hex: {exc}") from exc
        dev.configurations.append(parse_configuration(raw))
    validate_device(dev)
    return dev


