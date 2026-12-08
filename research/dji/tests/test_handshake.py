# SPDX-License-Identifier: GPL-2.0-or-later
import argparse
import io
import json
import unittest

from fpv_probe import cli, duml, handshake

from test_duml import G2_HEARTBEAT_RSP, G2_IDENTITY_RSP, G2_STATUS_PUSH


class FakeClock:
    def __init__(self):
        self.t = 0.0

    def __call__(self):
        return self.t

    def sleep(self, s):
        self.t += s


class FakeGoggles:
    """Scripted MI04 peer. `replies` maps request cmd -> bytes to queue (or None)."""

    def __init__(self, clock, replies=None, unsolicited=b"", fail_on_write=None, short_write=False):
        self.clock = clock
        self.replies = replies if replies is not None else {
            "00/00": bytes.fromhex(G2_HEARTBEAT_RSP), "00/ff": bytes.fromhex(G2_IDENTITY_RSP)}
        self.queue = bytearray(unsolicited)
        self.written = []
        self.fail_on_write = fail_on_write
        self.short_write = short_write
        self.closed = False

    def write(self, data, timeout_ms):
        f = duml.decode(data)
        if self.fail_on_write == f.cmd:
            raise IOError("pipe error")
        self.written.append(f)
        r = self.replies.get(f.cmd)
        if r:
            self.queue += r
        return len(data) - 1 if self.short_write else len(data)

    def read(self, size, timeout_ms):
        if not self.queue:
            self.clock.t += timeout_ms / 1000
            return b""
        self.clock.t += 0.005
        n = min(size, 64)  # force fragmented reads
        out = bytes(self.queue[:n])
        del self.queue[:n]
        return out

    def close(self):
        self.closed = True


def run(goggles, clock, plan=None):
    return handshake.run(goggles, plan or handshake.Plan(listen_s=1.0), clock=clock, sleep=clock.sleep)


class PlanTests(unittest.TestCase):
    def test_requests_match_documented_bytes(self):
        reqs = [duml.encode(f).hex() for f in handshake.Plan().requests()]
        self.assertEqual(reqs, ["551304032a1c0000400000000020000000b5b2", "550e04662a3c01004000ff002b4b"])

    def test_plan_bounds(self):
        for kw in ({"listen_s": 6}, {"reply_timeout_s": 3}, {"seq_start": 0xFFFF},
                   {"read_timeout_ms": 10}):
            with self.assertRaises(ValueError):
                handshake.Plan(**kw)

    def test_never_includes_simulator_mode(self):
        cmds = {f.cmd for f in handshake.Plan().requests()}
        self.assertEqual(cmds, {"00/00", "00/ff"})


class RunTests(unittest.TestCase):
    def test_happy_path_with_unsolicited_traffic(self):
        clock = FakeClock()
        g = FakeGoggles(clock, unsolicited=bytes.fromhex(G2_STATUS_PUSH) * 2)
        res = run(g, clock)
        self.assertEqual(res.status, "completed")
        self.assertEqual(res.usb_writes, 2)
        self.assertEqual([f.cmd for f in g.written], ["00/00", "00/ff"])
        self.assertTrue(res.exchanges[1]["identity_ascii"].startswith("E3T ZV900 AC"))
        self.assertEqual(res.unsolicited, {"14/0->10/1 09/43 req ack0": 2})
        self.assertLessEqual(res.duration_s, handshake.HARD_CAP_S)

    def test_rate_limit_between_writes(self):
        clock = FakeClock()
        res = run(FakeGoggles(clock), clock)
        gap = res.exchanges[1]["sent_at_s"] - res.exchanges[0]["sent_at_s"]
        self.assertGreaterEqual(gap, handshake.MIN_WRITE_INTERVAL_S)

    def test_no_reply_stops_without_retry(self):
        clock = FakeClock()
        g = FakeGoggles(clock, replies={})
        res = run(g, clock)
        self.assertEqual((res.status, res.stop_reason), ("stopped", "no_reply_heartbeat"))
        self.assertEqual(len(g.written), 1)

    def test_mismatched_reply_stops(self):
        clock = FakeClock()
        wrong = duml.encode(duml.Frame(duml.addr(28, 2), duml.addr(10, 1), 0, 0x00, 0x00,
                                       b"\x00", response=True, ack_type=2))
        res = run(FakeGoggles(clock, replies={"00/00": wrong}), clock)
        self.assertEqual(res.stop_reason, "mismatched_reply_heartbeat")
        self.assertEqual(res.usb_writes, 1)

    def test_error_status_stops(self):
        clock = FakeClock()
        e0 = duml.encode(duml.Frame(duml.addr(28, 1), duml.addr(10, 1), 1, 0x00, 0xFF,
                                    b"\xe0", response=True, ack_type=2))
        g = FakeGoggles(clock, replies={"00/00": bytes.fromhex(G2_HEARTBEAT_RSP), "00/ff": e0})
        res = run(g, clock)
        self.assertEqual(res.stop_reason, "error_status_identity")
        self.assertEqual(res.exchanges[1]["reply_status"], "e0")

    def test_transport_error_stops(self):
        clock = FakeClock()
        res = run(FakeGoggles(clock, fail_on_write="00/ff"), clock)
        self.assertTrue(res.stop_reason.startswith("transport_error"))
        self.assertEqual(res.usb_writes, 1)

    def test_short_write_stops(self):
        clock = FakeClock()
        res = run(FakeGoggles(clock, short_write=True), clock)
        self.assertEqual(res.stop_reason, "short_write_heartbeat")

    def test_goggles_requests_are_never_answered(self):
        clock = FakeClock()
        req81 = duml.encode(duml.Frame(duml.addr(28, 5), duml.addr(10, 1), 77, 0x00, 0x81,
                                       b"ZV900".ljust(64, b"\x00"), ack_type=2))
        g = FakeGoggles(clock, unsolicited=req81 * 3)
        res = run(g, clock)
        self.assertEqual(res.usb_writes, 2)
        self.assertEqual(res.unsolicited["28/5->10/1 00/81 req ack2"], 3)
        self.assertEqual(res.unsolicited_examples["28/5->10/1 00/81 req ack2"]["payload_len"], 64)

    def test_flood_delays_reply_and_session_stays_bounded(self):
        # A flood queued ahead of the reply must not stretch the reply window.
        clock = FakeClock()
        g = FakeGoggles(clock, unsolicited=bytes.fromhex(G2_STATUS_PUSH) * 100000)
        res = run(g, clock, handshake.Plan(listen_s=5.0))
        self.assertEqual(res.stop_reason, "no_reply_heartbeat")
        self.assertEqual(res.usb_writes, 1)
        self.assertLessEqual(res.duration_s, 1.0 + 0.3)

    def test_listen_phase_bounded_with_endless_traffic(self):
        clock2 = FakeClock()
        g2 = FakeGoggles(clock2)
        g2.replies["00/ff"] = bytes.fromhex(G2_IDENTITY_RSP) + bytes.fromhex(G2_STATUS_PUSH) * 100000
        res2 = handshake.run(g2, handshake.Plan(listen_s=5.0), clock=clock2, sleep=clock2.sleep)
        self.assertEqual(res2.status, "completed")
        self.assertLessEqual(res2.duration_s, handshake.HARD_CAP_S + 0.1)


def hs_args(**kw):
    base = dict(execute=False, libusb=None, bus=None, address=None, seq_start=0, listen=1.0,
                raw_out=None, compact=False)
    base.update(kw)
    return argparse.Namespace(**base)


class CliHandshakeTests(unittest.TestCase):
    def call(self, args, factory=None, conflicts=()):
        out, err = io.StringIO(), io.StringIO()
        code = cli.run_handshake(args, out, err, transport_factory=factory,
                                 conflict_check=lambda: list(conflicts))
        return code, json.loads(out.getvalue()), err.getvalue()

    def test_dry_run_touches_nothing(self):
        def factory(_):
            raise AssertionError("dry run must not open USB")
        code, doc, _ = self.call(hs_args(), factory)
        self.assertEqual(code, cli.EXIT_OK)
        self.assertEqual(doc["status"], "dry_run")
        self.assertEqual(doc["usb_writes"], 0)
        self.assertEqual(len(doc["plan"]["requests"]), 2)

    def test_dry_run_via_main(self):
        out, err = io.StringIO(), io.StringIO()
        self.assertEqual(cli.main(["handshake"], out=out, err=err), cli.EXIT_OK)
        self.assertEqual(json.loads(out.getvalue())["status"], "dry_run")

    def test_execute_refused_when_dji_assistant_running(self):
        def factory(_):
            raise AssertionError("must not open USB when a conflict exists")
        code, doc, err = self.call(hs_args(execute=True), factory, conflicts=["7506 DJIService"])
        self.assertEqual(code, cli.EXIT_REFUSED)
        self.assertEqual(doc["usb_writes"], 0)
        self.assertIn("DJI Assistant", err)

    def test_execute_with_fake_goggles_releases(self):
        clock_holder = {}

        def factory(_):
            clock = FakeClock()
            g = FakeGoggles(clock)
            clock_holder["g"] = g
            # real clock is used by cli; make reads fast by returning data immediately
            return g
        code, doc, _ = self.call(hs_args(execute=True, listen=0.0), factory)
        self.assertEqual(code, cli.EXIT_OK)
        self.assertEqual(doc["usb_writes"], 2)
        self.assertTrue(clock_holder["g"].closed)
        self.assertIn("not evidence of video", doc["interpretation"])

    def test_open_failure_is_clean(self):
        def factory(_):
            raise OSError("Access denied (insufficient permissions)")
        code, doc, _ = self.call(hs_args(execute=True), factory)
        self.assertEqual(code, cli.EXIT_BACKEND)
        self.assertEqual(doc["usb_writes"], 0)

    def test_invalid_plan_refused(self):
        code, doc, _ = self.call(hs_args(listen=9.0))
        self.assertEqual(code, cli.EXIT_REFUSED)


if __name__ == "__main__":
    unittest.main()


class BacklogRegressionTests(unittest.TestCase):
    """Frames arriving in the same read after an awaited reply must not be dropped."""

    def test_frames_after_reply_in_same_read_are_counted(self):
        clock = FakeClock()
        g = FakeGoggles(clock, replies={
            "00/00": bytes.fromhex(G2_HEARTBEAT_RSP) + bytes.fromhex(G2_STATUS_PUSH) * 2,
            "00/ff": bytes.fromhex(G2_IDENTITY_RSP)})
        g.read = lambda size, timeout_ms, _g=g: (lambda d: (_g.queue.clear(), d)[1])(bytes(_g.queue)) \
            if _g.queue else (setattr(clock, "t", clock.t + timeout_ms / 1000) or b"")
        res = run(g, clock)
        self.assertEqual(res.status, "completed")
        self.assertEqual(res.unsolicited.get("14/0->10/1 09/43 req ack0"), 2)
