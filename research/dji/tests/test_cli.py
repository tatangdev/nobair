# SPDX-License-Identifier: GPL-2.0-or-later
import io
import json
import os
import tempfile
import time
import unittest

from fpv_probe import cli
from fpv_probe.backend import BackendError, FixtureBackend, PyUsbBackend, convert_pyusb_device
from fpv_probe.descriptors import parse_configuration

from synthetic import configuration, fixture_device, g2_pc_mode_config, g2_pc_mode_interfaces

FIXTURE_DIR = os.path.join(os.path.dirname(__file__), "..", "fixtures")


def write_fixture(devices):
    fd, path = tempfile.mkstemp(suffix=".json")
    with os.fdopen(fd, "w") as fh:
        json.dump({"synthetic": True, "devices": devices}, fh)
    return path


def run(argv, backend_factory=None):
    out, err = io.StringIO(), io.StringIO()
    code = cli.main(argv, backend_factory=backend_factory, out=out, err=err)
    doc = json.loads(out.getvalue()) if out.getvalue() else None
    return code, doc, err.getvalue()


class StaticBackend:
    name = "static"

    def __init__(self, fn):
        self.enumerate = fn


class DiscoverTests(unittest.TestCase):
    def setUp(self):
        self.paths = []

    def tearDown(self):
        for p in self.paths:
            os.unlink(p)

    def fixture(self, devices):
        p = write_fixture(devices)
        self.paths.append(p)
        return p

    def test_no_device_is_clean_success(self):
        code, doc, err = run(["discover", "--fixture", self.fixture([])])
        self.assertEqual(code, cli.EXIT_OK)
        self.assertEqual(doc["status"], "no_dji_device")
        self.assertEqual(doc["devices"], [])
        self.assertEqual(doc["usb_writes"], 0)
        self.assertIn("no DJI", err)

    def test_non_dji_devices_are_not_described(self):
        other = fixture_device(vid="05ac", pid="12a8")
        code, doc, _ = run(["discover", "--fixture", self.fixture([other]), "--all"])
        self.assertEqual(doc["status"], "no_dji_device")
        self.assertEqual(doc["other_devices"], [{"vid_pid": "05ac:12a8", "bus": 1, "address": 5,
                                                  "speed": "high"}])

    def test_single_g2_like_device(self):
        code, doc, _ = run(["discover", "--fixture", self.fixture([fixture_device()])])
        self.assertEqual(code, cli.EXIT_OK)
        self.assertEqual(doc["status"], "found")
        dji = doc["devices"][0]["dji"]
        self.assertEqual(dji["mode_hint"], "pc")
        self.assertEqual(dji["vendor_bulk_interfaces"], [3, 4, 5, 6, 7])
        self.assertTrue(dji["mi04_check"]["matches"])
        self.assertFalse(dji["model_identified"])

    def test_mi04_mismatch_reported(self):
        ifs = g2_pc_mode_interfaces()
        ifs[4] = (4, 0, (0xFF, 0x43, 0x01), [(0x04, 2, 64, 0), (0x85, 2, 64, 0)])
        dev = fixture_device(config_hex=configuration(ifs).hex())
        _, doc, _ = run(["discover", "--fixture", self.fixture([dev])])
        check = doc["devices"][0]["dji"]["mi04_check"]
        self.assertFalse(check["matches"])
        self.assertTrue(any("endpoints differ" in d for d in check["differences"]))

    def test_mfi_pid_and_unknown_pid(self):
        mfi = fixture_device(pid="1002", address=6, config_hex=configuration([
            (0, 0, (0xFF, 0xF0, 0x00), [(0x81, 2, 512, 0), (0x01, 2, 512, 0)])]).hex())
        unknown = fixture_device(pid="abcd", address=7)
        _, doc, _ = run(["discover", "--fixture", self.fixture([mfi, unknown])])
        hints = sorted(d["dji"]["mode_hint"] for d in doc["devices"])
        self.assertEqual(hints, ["mfi", "unknown"])
        self.assertIn("warning", doc)

    def test_bad_fixture_is_backend_error(self):
        bad = fixture_device(config_hex="0902ff")
        code, doc, err = run(["discover", "--fixture", self.fixture([bad])])
        self.assertEqual(code, cli.EXIT_BACKEND)
        self.assertEqual(doc["status"], "error")

    def test_missing_fixture_file(self):
        code, doc, _ = run(["discover", "--fixture", "/nonexistent/fixture.json"])
        self.assertEqual(code, cli.EXIT_BACKEND)

    def test_compact_output_is_single_line(self):
        out, err = io.StringIO(), io.StringIO()
        cli.main(["discover", "--compact", "--fixture", self.fixture([])], out=out, err=err)
        self.assertEqual(out.getvalue().count("\n"), 1)

    def test_committed_fixture_parses(self):
        path = os.path.join(FIXTURE_DIR, "synthetic_g2_pc_mode.json")
        code, doc, _ = run(["discover", "--fixture", path])
        self.assertEqual(code, cli.EXIT_OK)
        self.assertEqual(doc["dji_device_count"], 1)
        self.assertTrue(doc["devices"][0]["dji"]["mi04_check"]["matches"])


class InspectTests(unittest.TestCase):
    def setUp(self):
        self.path = write_fixture([fixture_device(address=5), fixture_device(address=9)])

    def tearDown(self):
        os.unlink(self.path)

    def test_ambiguous_fails_closed(self):
        code, doc, err = run(["inspect", "--fixture", self.path])
        self.assertEqual(code, cli.EXIT_AMBIGUOUS)
        self.assertEqual(doc["status"], "ambiguous")
        self.assertEqual(len(doc["candidates"]), 2)
        self.assertNotIn("device", doc)

    def test_explicit_selection(self):
        code, doc, _ = run(["inspect", "--fixture", self.path, "--bus", "1", "--address", "9"])
        self.assertEqual(code, cli.EXIT_OK)
        self.assertEqual(doc["device"]["address"], 9)

    def test_no_match(self):
        code, doc, _ = run(["inspect", "--fixture", self.path, "--address", "42"])
        self.assertEqual(code, cli.EXIT_NO_DEVICE)
        self.assertEqual(doc["status"], "no_device")


class DisabledCommandTests(unittest.TestCase):
    def test_capture_disabled(self):
        code, doc, err = run(["capture"])
        self.assertEqual(code, cli.EXIT_DISABLED)
        self.assertIsNone(doc)
        self.assertIn("not implemented", err)


class TimeoutTests(unittest.TestCase):
    def test_enumeration_timeout(self):
        factory = lambda args: StaticBackend(lambda: time.sleep(2) or [])
        code, doc, err = run(["discover", "--timeout", "0.1"], backend_factory=factory)
        self.assertEqual(code, cli.EXIT_BACKEND)
        self.assertIn("did not finish", doc["error"])

    def test_backend_error_propagates(self):
        def boom():
            raise BackendError("PyUSB is not installed")
        code, doc, err = run(["discover"], backend_factory=lambda a: StaticBackend(boom))
        self.assertEqual(code, cli.EXIT_BACKEND)
        self.assertIn("PyUSB", err)

    def test_nonpositive_timeout_rejected(self):
        code, _, _ = run(["discover", "--timeout", "0", "--fixture", "x"])
        self.assertEqual(code, cli.EXIT_BACKEND)


# ---- fake PyUSB objects: any forbidden call fails the test -----------------

FORBIDDEN = ("set_configuration", "get_active_configuration", "reset", "read", "write",
             "ctrl_transfer", "detach_kernel_driver", "attach_kernel_driver",
             "is_kernel_driver_active", "set_interface_altsetting", "clear_halt",
             "manufacturer", "product", "serial_number")


class Forbidden:
    def __getattr__(self, name):
        if name in FORBIDDEN:
            raise AssertionError(f"forbidden USB operation: {name}")
        raise AttributeError(name)


class FakeEp(Forbidden):
    def __init__(self, ep):
        self.bEndpointAddress, self.bmAttributes = ep.address, ep.attributes
        self.wMaxPacketSize, self.bInterval = ep.max_packet_size, ep.interval


class FakeIntf(Forbidden):
    def __init__(self, i):
        self.bInterfaceNumber, self.bAlternateSetting = i.number, i.alternate
        self.bInterfaceClass, self.bInterfaceSubClass = i.interface_class, i.subclass
        self.bInterfaceProtocol = i.protocol
        self._eps = [FakeEp(e) for e in i.endpoints]

    def __iter__(self):
        return iter(self._eps)


class FakeCfg(Forbidden):
    def __init__(self, c):
        self.bConfigurationValue, self.bmAttributes = c.value, c.attributes
        self.bMaxPower = c.max_power_ma // 2
        self._ifs = [FakeIntf(i) for i in c.interfaces]

    def __iter__(self):
        return iter(self._ifs)


class FakeDev(Forbidden):
    def __init__(self, vid, pid, raw_cfg=None, broken=False):
        self.idVendor, self.idProduct = vid, pid
        self.bus, self.address, self.port_numbers, self.speed = 2, 3, (1, 2), 3
        self.bcdUSB, self.bcdDevice, self.bDeviceClass = 0x0210, 0x0409, 0
        self.bNumConfigurations = 1
        self._cfgs = [] if raw_cfg is None else [FakeCfg(parse_configuration(raw_cfg))]
        self._broken = broken

    def __iter__(self):
        if self._broken:
            raise OSError("access denied")
        return iter(self._cfgs)


class FakeCore:
    def __init__(self, devices):
        self.devices = devices

    def find(self, find_all=False, backend=None):
        assert find_all and backend is not None
        return iter(self.devices)


class FakeBackendMod:
    def get_backend(self, find_library=None):
        return object()


class PyUsbConversionTests(unittest.TestCase):
    def test_conversion_reads_cached_descriptors_only(self):
        dev = convert_pyusb_device(FakeDev(0x2CA3, 0x0020, g2_pc_mode_config()))
        self.assertEqual(dev.vid_pid, "2ca3:0020")
        self.assertEqual(dev.speed, "high")
        self.assertEqual(dev.port_path, [1, 2])
        self.assertEqual(len(dev.configurations[0].interfaces), 8)
        self.assertEqual(dev.to_json()["bcd_usb"], "2.10")

    def test_descriptor_failure_is_noted_not_fatal(self):
        dev = convert_pyusb_device(FakeDev(0x2CA3, 0x0020, broken=True))
        self.assertEqual(dev.configurations, [])
        self.assertIn("access denied", dev.notes[0])

    def test_backend_end_to_end_with_fakes(self):
        fakes = [FakeDev(0x2CA3, 0x0020, g2_pc_mode_config()), FakeDev(0x05AC, 0x8104)]
        backend = PyUsbBackend(libusb_path="/nonexistent",
                               importer=lambda: (FakeCore(fakes), FakeBackendMod()))
        code, doc, _ = run(["discover"], backend_factory=lambda a: backend)
        self.assertEqual(code, cli.EXIT_OK)
        self.assertEqual(doc["backend"], "pyusb")
        self.assertEqual(doc["dji_device_count"], 1)

    def test_missing_pyusb_reports_clearly(self):
        def importer():
            raise BackendError("PyUSB is not installed")
        code, doc, err = run(["discover"], backend_factory=lambda a: PyUsbBackend(importer=importer))
        self.assertEqual(code, cli.EXIT_BACKEND)
        self.assertIn("PyUSB is not installed", doc["error"])

    def test_fixture_backend_requires_devices_list(self):
        p = write_fixture([])
        try:
            with open(p, "w") as fh:
                fh.write("[]")
            with self.assertRaises(BackendError):
                FixtureBackend(p).enumerate()
        finally:
            os.unlink(p)


if __name__ == "__main__":
    unittest.main()
