# SPDX-License-Identifier: GPL-2.0-or-later
"""PyUSB transport for MI04. Used only by `handshake --execute` (approval-gated).

Allowed operations: claim interface 4, bulk OUT 0x04, bulk IN 0x85, release.
Not performed: set_configuration, detach_kernel_driver, reset, clear_halt,
alternate settings, any other interface or endpoint.

Implicit operations by PyUSB/libusb that the operator must know about:
- claim/open: libusb opens the device (macOS: USBDeviceOpenSeize) and the
  interface.
- first transfer: PyUSB issues a standard GET_CONFIGURATION control read to
  find the active configuration (read-only, does not change it).
- read timeouts: on macOS, libusb aborts the pipe and clears the endpoint halt
  after a timed-out transfer (goggles-bridge docs/PROTOCOL.md:29). Using a
  200 ms read timeout over a ~5 s session means up to ~25 such clears on IN 0x85.
"""

from __future__ import annotations

import subprocess
from typing import Any, Callable, List, Optional, Tuple

from .analysis import check_mi04, select
from .backend import BackendError, PyUsbBackend, _import_pyusb, convert_pyusb_device

INTERFACE = 4
EP_OUT = 0x04
EP_IN = 0x85
CONFLICTING_PROCESSES = ("DJIService", "DJI Assistant")


def conflicting_processes(runner: Callable[..., Any] = subprocess.run) -> List[str]:
    found = []
    for name in CONFLICTING_PROCESSES:
        proc = runner(["pgrep", "-fl", name], capture_output=True, text=True)
        if proc.returncode == 0 and proc.stdout.strip():
            found.extend(line for line in proc.stdout.strip().splitlines() if line)
    return sorted(set(found))


class Mi04Transport:
    def __init__(self, raw_device: Any, usb_util: Any, usb_core: Any):
        self._dev = raw_device
        self._util = usb_util
        self._core = usb_core
        self._claimed = False

    @classmethod
    def open(cls, libusb_path: Optional[str], bus: Optional[int], address: Optional[int],
             importer: Callable[[], Tuple[Any, Any]] = _import_pyusb) -> "Mi04Transport":
        usb_core, usb_backend_mod = importer()
        import usb.util as usb_util  # type: ignore  # available whenever importer succeeded
        backend = PyUsbBackend(libusb_path=libusb_path)._backend(usb_backend_mod)
        raws = list(usb_core.find(find_all=True, backend=backend, idVendor=0x2CA3, idProduct=0x0020))
        converted = [convert_pyusb_device(r) for r in raws]
        sel = select(converted, bus=bus, address=address, vid_pid="2ca3:0020")
        if sel["status"] != "ok":
            raise BackendError(f"device selection: {sel['status']} {sel['candidates']}")
        check = check_mi04(sel["device"])
        if not check["matches"]:
            raise BackendError(f"MI04 descriptor mismatch: {check}")
        raw = raws[converted.index(sel["device"])]
        t = cls(raw, usb_util, usb_core)
        usb_util.claim_interface(raw, INTERFACE)
        t._claimed = True
        return t

    def write(self, data: bytes, timeout_ms: int) -> int:
        return int(self._dev.write(EP_OUT, data, timeout_ms))

    def read(self, size: int, timeout_ms: int) -> bytes:
        try:
            return bytes(self._dev.read(EP_IN, size, timeout_ms))
        except self._core.USBTimeoutError:
            return b""

    def close(self) -> None:
        try:
            if self._claimed:
                self._util.release_interface(self._dev, INTERFACE)
        finally:
            self._claimed = False
            self._util.dispose_resources(self._dev)


# ---------------------------------------------------------------------------
# B3a: passive readers on the other vendor interfaces (IN endpoints only).

EXTRA_IN_ENDPOINTS = {3: 0x84, 5: 0x86, 6: 0x87, 7: 0x88}


class PassiveReaders:
    """Claim extra vendor interfaces and only READ their IN endpoints in threads.

    Never writes to any OUT endpoint, never sets alternate settings. Each
    reader stops on the stop event, on a non-timeout USB error, or when its
    byte budget is reached. Release happens in stop().
    """

    def __init__(self, dev: Any, usb_util: Any, usb_core: Any,
                 endpoints: Optional[dict] = None, read_timeout_ms: int = 200,
                 byte_budget: int = 64 * 1024 * 1024, raw_prefix: Optional[str] = None,
                 clock: Callable[[], float] = None):
        import threading
        import time as _time
        self._dev, self._util, self._core = dev, usb_util, usb_core
        self.endpoints = dict(endpoints or EXTRA_IN_ENDPOINTS)
        self.read_timeout_ms = read_timeout_ms
        self.byte_budget = byte_budget
        self.raw_prefix = raw_prefix
        self.clock = clock or _time.monotonic
        self._stop = threading.Event()
        self._threads = []
        self._claimed = []
        self.stats = {}
        self._t0 = None
        self._lock = threading.Lock()

    @classmethod
    def from_transport(cls, transport: "Mi04Transport", **kw) -> "PassiveReaders":
        return cls(transport._dev, transport._util, transport._core, **kw)

    def start(self) -> None:
        import threading
        from .duml import StreamSplitter
        from .logiclink import Demuxer
        from .registration import VideoScan
        self._t0 = self.clock()
        for intf, ep in self.endpoints.items():
            st = {"endpoint": f"0x{ep:02x}", "claimed": False, "bytes": 0, "reads": 0, "max_read": 0,
                  "first_data_s": None, "last_data_s": None, "error": None,
                  "_scan": VideoScan(), "_duml": StreamSplitter(), "_ll": Demuxer(), "duml_cmds": {}}
            self.stats[intf] = st
            try:
                self._util.claim_interface(self._dev, intf)
                st["claimed"] = True
                self._claimed.append(intf)
            except Exception as exc:
                st["error"] = f"claim failed: {exc}"
                continue
            th = threading.Thread(target=self._loop, args=(intf, ep, st), daemon=True,
                                  name=f"passive-MI{intf:02d}")
            self._threads.append(th)
            th.start()

    def _loop(self, intf: int, ep: int, st: dict) -> None:
        fh = open(f"{self.raw_prefix}-MI{intf:02d}.bin", "ab") if self.raw_prefix else None
        try:
            while not self._stop.is_set() and st["bytes"] < self.byte_budget:
                try:
                    data = bytes(self._dev.read(ep, 16384, self.read_timeout_ms))
                except self._core.USBTimeoutError:
                    continue
                except Exception as exc:
                    st["error"] = f"read: {exc}"
                    return
                if not data:
                    continue
                now = self.clock() - self._t0
                with self._lock:
                    st["reads"] += 1
                    st["bytes"] += len(data)
                    st["max_read"] = max(st["max_read"], len(data))
                    st["first_data_s"] = st["first_data_s"] if st["first_data_s"] is not None else round(now, 3)
                    st["last_data_s"] = round(now, 3)
                    st["_scan"].feed(data)
                    for f in st["_duml"].feed(data):
                        st["duml_cmds"][f.cmd] = st["duml_cmds"].get(f.cmd, 0) + 1
                    st["_ll"].feed(data)
                if fh:
                    fh.write(data)
        finally:
            if fh:
                fh.close()

    def stop(self, join_timeout_s: float = 2.0) -> None:
        self._stop.set()
        for th in self._threads:
            th.join(join_timeout_s)
        for intf in self._claimed:
            try:
                self._util.release_interface(self._dev, intf)
            except Exception as exc:
                self.stats[intf]["error"] = (self.stats[intf]["error"] or "") + f" release: {exc}"
        self._claimed = []

    def summary(self) -> dict:
        out = {}
        with self._lock:
            for intf, st in self.stats.items():
                ll = st["_ll"].stats
                out[f"MI{intf:02d}"] = {
                    **{k: v for k, v in st.items() if not k.startswith("_")},
                    "video_scan": st["_scan"].to_json(),
                    "logiclink": {"packets": ll.packets, "by_port": {hex(k): v for k, v in ll.by_port.items()}},
                    "duml_frames": sum(st["duml_cmds"].values()),
                }
        return out
