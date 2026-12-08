# SPDX-License-Identifier: GPL-2.0-or-later
"""Device enumeration backends.

PyUsbBackend reads only descriptors that libusb caches at enumeration. It
deliberately avoids anything that opens the device or issues USB requests:
no dev.manufacturer/product/serial_number (string descriptors need control
transfers), no get_active_configuration(), set_configuration(),
claim_interface(), detach_kernel_driver(), reset(), read() or write().

FixtureBackend loads synthetic/recorded descriptor JSON for offline use.
"""

from __future__ import annotations

import json
import os
from pathlib import Path
from typing import Any, Callable, List, Optional

from .descriptors import (Configuration, DescriptorError, Device, Endpoint, Interface,
                          device_from_json, validate_device)


class BackendError(RuntimeError):
    """Enumeration could not run (missing dependency, no libusb, permission)."""


DEFAULT_LIBUSB_CANDIDATES = (
    "/opt/homebrew/lib/libusb-1.0.dylib",
    "/usr/local/lib/libusb-1.0.dylib",
)

SPEED_NAMES = {0: "unknown", 1: "low", 2: "full", 3: "high", 4: "super", 5: "super-plus"}


class FixtureBackend:
    name = "fixture"

    def __init__(self, path: str):
        self.path = path

    def enumerate(self) -> List[Device]:
        try:
            data = json.loads(Path(self.path).read_text(encoding="utf-8"))
        except (OSError, ValueError) as exc:
            raise BackendError(f"cannot read fixture {self.path}: {exc}") from exc
        items = data.get("devices") if isinstance(data, dict) else None
        if not isinstance(items, list):
            raise BackendError("fixture must be an object with a 'devices' list")
        return [device_from_json(item) for item in items]


class PyUsbBackend:
    name = "pyusb"

    def __init__(self, libusb_path: Optional[str] = None,
                 importer: Optional[Callable[[], Any]] = None):
        self.libusb_path = libusb_path
        self._importer = importer or _import_pyusb

    def _backend(self, usb_backend_mod):
        paths = [self.libusb_path] if self.libusb_path else list(DEFAULT_LIBUSB_CANDIDATES)
        for p in paths:
            if p and os.path.exists(p):
                backend = usb_backend_mod.get_backend(find_library=lambda _name, p=p: p)
                if backend is not None:
                    return backend
        backend = usb_backend_mod.get_backend()  # PyUSB default library search
        if backend is None:
            raise BackendError(
                "libusb-1.0 not found. Install it (brew install libusb) or pass --libusb PATH.")
        return backend

    def enumerate(self) -> List[Device]:
        usb_core, usb_backend_mod = self._importer()
        backend = self._backend(usb_backend_mod)
        try:
            raw_devices = list(usb_core.find(find_all=True, backend=backend))
        except Exception as exc:  # pyusb raises USBError/NoBackendError subclasses
            raise BackendError(f"USB enumeration failed: {exc}") from exc
        devices = []
        for raw in raw_devices:
            devices.append(convert_pyusb_device(raw))
        return devices


def _import_pyusb():
    try:
        import usb.core  # type: ignore
        import usb.backend.libusb1  # type: ignore
    except ImportError as exc:
        raise BackendError(
            "PyUSB is not installed. See research/dji/README.md for the venv setup, "
            "or use --fixture for offline runs.") from exc
    return usb.core, usb.backend.libusb1


def convert_pyusb_device(raw: Any) -> Device:
    """Convert a PyUSB Device using cached descriptor attributes only."""
    dev = Device(
        vendor_id=int(raw.idVendor),
        product_id=int(raw.idProduct),
        bus=_maybe_int(getattr(raw, "bus", None)),
        address=_maybe_int(getattr(raw, "address", None)),
        port_path=_maybe_list(getattr(raw, "port_numbers", None)),
        speed=SPEED_NAMES.get(_maybe_int(getattr(raw, "speed", None)) or 0, "unknown"),
        bcd_usb=_maybe_int(getattr(raw, "bcdUSB", None)),
        bcd_device=_maybe_int(getattr(raw, "bcdDevice", None)),
        device_class=_maybe_int(getattr(raw, "bDeviceClass", None)),
    )
    num_cfg = _maybe_int(getattr(raw, "bNumConfigurations", None)) or 0
    try:
        # Iterating a PyUSB Device yields Configuration objects built from
        # libusb_get_config_descriptor (cached; no set/get configuration).
        for cfg_raw in raw:
            cfg = Configuration(value=int(cfg_raw.bConfigurationValue),
                                attributes=int(cfg_raw.bmAttributes),
                                max_power_ma=int(cfg_raw.bMaxPower) * 2)
            for intf_raw in cfg_raw:
                intf = Interface(number=int(intf_raw.bInterfaceNumber),
                                 alternate=int(intf_raw.bAlternateSetting),
                                 interface_class=int(intf_raw.bInterfaceClass),
                                 subclass=int(intf_raw.bInterfaceSubClass),
                                 protocol=int(intf_raw.bInterfaceProtocol))
                for ep_raw in intf_raw:
                    intf.endpoints.append(Endpoint(address=int(ep_raw.bEndpointAddress),
                                                   attributes=int(ep_raw.bmAttributes),
                                                   max_packet_size=int(ep_raw.wMaxPacketSize),
                                                   interval=int(ep_raw.bInterval)))
                cfg.interfaces.append(intf)
            dev.configurations.append(cfg)
    except Exception as exc:  # descriptor read failure on one device must not abort the run
        dev.configurations = []
        dev.notes.append(f"configuration descriptors unavailable: {type(exc).__name__}: {exc}")
    if num_cfg and not dev.configurations and not dev.notes:
        dev.notes.append("device reports configurations but none were readable")
    try:
        validate_device(dev)
    except DescriptorError as exc:
        dev.configurations = []
        dev.notes.append(f"descriptors rejected by bounds check: {exc}")
    return dev


def _maybe_int(value: Any) -> Optional[int]:
    try:
        return None if value is None else int(value)
    except (TypeError, ValueError):
        return None


def _maybe_list(value: Any) -> Optional[List[int]]:
    if value is None:
        return None
    try:
        return [int(v) for v in value]
    except (TypeError, ValueError):
        return None
