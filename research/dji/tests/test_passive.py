# SPDX-License-Identifier: GPL-2.0-or-later
import threading
import time
import unittest

from fpv_probe import mi04

from test_duml import G2_STATUS_PUSH
from test_registration import fake_video


class Timeout(Exception):
    pass


class FakeCore:
    USBTimeoutError = Timeout


class FakeUtil:
    def __init__(self, fail_claim=()):
        self.claimed, self.released, self.fail_claim = [], [], set(fail_claim)

    def claim_interface(self, dev, intf):
        if intf in self.fail_claim:
            raise OSError("Access denied")
        self.claimed.append(intf)

    def release_interface(self, dev, intf):
        self.released.append(intf)


class FakeDev:
    def __init__(self, scripts, error_eps=()):
        self.scripts = {ep: list(chunks) for ep, chunks in scripts.items()}
        self.error_eps = set(error_eps)
        self.lock = threading.Lock()

    def read(self, ep, size, timeout_ms):
        if ep in self.error_eps:
            raise OSError("pipe stalled")
        with self.lock:
            q = self.scripts.get(ep)
            if q:
                return q.pop(0)
        time.sleep(timeout_ms / 1000)
        raise Timeout()

    def write(self, *a, **k):
        raise AssertionError("passive readers must never write")

    def set_interface_altsetting(self, *a, **k):
        raise AssertionError("no alt settings")


class PassiveReaderTests(unittest.TestCase):
    def run_readers(self, dev, util, seconds=0.3):
        r = mi04.PassiveReaders(dev, util, FakeCore, read_timeout_ms=50)
        r.start()
        time.sleep(seconds)
        r.stop()
        return r.summary()

    def test_per_interface_accounting_and_video_scan(self):
        dev = FakeDev({0x86: [fake_video(), fake_video()], 0x84: [bytes.fromhex(G2_STATUS_PUSH)]})
        util = FakeUtil()
        s = self.run_readers(dev, util)
        self.assertEqual(sorted(util.claimed), [3, 5, 6, 7])
        self.assertEqual(sorted(util.released), [3, 5, 6, 7])
        self.assertEqual(s["MI05"]["video_scan"]["logiclink_video_headers"], 2)
        self.assertEqual(s["MI05"]["logiclink"]["by_port"], {"0x574a": 2})
        self.assertEqual(s["MI03"]["duml_cmds"], {"09/43": 1})
        self.assertEqual(s["MI06"]["bytes"], 0)
        self.assertIsNone(s["MI07"]["first_data_s"])

    def test_claim_failure_is_recorded_and_others_continue(self):
        util = FakeUtil(fail_claim=(6,))
        s = self.run_readers(FakeDev({0x88: [b"\x00" * 10]}), util)
        self.assertIn("claim failed", s["MI06"]["error"])
        self.assertFalse(s["MI06"]["claimed"])
        self.assertNotIn(6, util.released)
        self.assertEqual(s["MI07"]["bytes"], 10)

    def test_read_error_stops_that_reader_only(self):
        util = FakeUtil()
        s = self.run_readers(FakeDev({0x86: [b"abc"]}, error_eps=(0x84,)), util)
        self.assertIn("pipe stalled", s["MI03"]["error"])
        self.assertEqual(s["MI05"]["bytes"], 3)
        self.assertIn(3, util.released)

    def test_byte_budget(self):
        dev = FakeDev({0x86: [b"x" * 100] * 50})
        r = mi04.PassiveReaders(dev, FakeUtil(), FakeCore, read_timeout_ms=50, byte_budget=250)
        r.start()
        time.sleep(0.3)
        r.stop()
        self.assertLessEqual(r.summary()["MI05"]["bytes"], 300)

    def test_mi04_is_never_touched(self):
        self.assertNotIn(4, mi04.EXTRA_IN_ENDPOINTS)
        self.assertTrue(all(ep & 0x80 for ep in mi04.EXTRA_IN_ENDPOINTS.values()))


if __name__ == "__main__":
    unittest.main()


class CliIntegrationTests(unittest.TestCase):
    def test_readers_started_stopped_and_reported(self):
        import argparse, io, json
        from fpv_probe import cli
        from test_handshake import FakeClock
        from test_registration import RegFake
        events = []

        class Readers:
            def start(self):
                events.append("start")

            def stop(self):
                events.append("stop")

            def summary(self):
                return {"MI05": {"bytes": 0}}

        g = RegFake(FakeClock(), version_reply=b"\xe3")
        args = argparse.Namespace(command="register", execute=True, libusb=None, bus=None, address=None,
                                  seq_start=0, listen=0.5, raw_out=None, compact=True,
                                  continue_after_version_reject=True, passive_extra=True)
        out, err = io.StringIO(), io.StringIO()
        code = cli.run_handshake(args, out, err, transport_factory=lambda a: g, conflict_check=lambda: [],
                                 readers_factory=lambda t, **kw: Readers())
        doc = json.loads(out.getvalue())
        self.assertEqual(code, cli.EXIT_OK)
        self.assertEqual(events, ["start", "stop"])
        self.assertTrue(g.closed)
        self.assertEqual(doc["passive_extra"]["results"], {"MI05": {"bytes": 0}})
