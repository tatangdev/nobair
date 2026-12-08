# SPDX-License-Identifier: GPL-2.0-or-later
import io
import json
import unittest

from fpv_probe import cli, duml, identity_reply as ir

from test_duml import G2_HEARTBEAT_RSP, G2_STATUS_PUSH
from test_handshake import FakeClock, FakeGoggles, hs_args

# 00/81 record as observed from our Goggles 2 (fw 01.13) during H1, 2026-12-07.
OBSERVED_RECORD = (b"ZV900".ljust(32, b"\0") + bytes.fromhex("051c000000000000") * 2).ljust(64, b"\0")


def probe(seq=717, record=OBSERVED_RECORD, ack=2, src=(28, 5)):
    return duml.encode(duml.Frame(duml.addr(*src), duml.addr(10, 1), seq, 0x00, 0x81, record, ack_type=ack))


def followup_82(seq=718):
    rec = bytearray(OBSERVED_RECORD)
    rec[36] = 0x02
    return duml.encode(duml.Frame(duml.addr(28, 5), duml.addr(10, 1), seq, 0x00, 0x82, bytes(rec), ack_type=2))


def goggles(clock, after_hb=b"", after_reply=b"", unsolicited=b""):
    replies = {"00/00": bytes.fromhex(G2_HEARTBEAT_RSP) + after_hb}
    if after_reply:
        replies["00/81"] = after_reply
    return FakeGoggles(clock, replies=replies, unsolicited=unsolicited)


def run(g, clock, **kw):
    return ir.run(g, ir.Plan(**kw), clock=clock, sleep=clock.sleep)


def observation(res):
    return [e for e in res.exchanges if e["name"] == "observation"][0]


class PayloadTests(unittest.TestCase):
    def test_reply_layout_third_eye_offsets(self):
        p = ir.reply_payload(OBSERVED_RECORD)
        self.assertEqual(len(p), 64)
        self.assertEqual(p[0], 0x00)
        self.assertEqual(p[1:33].rstrip(b"\0"), b"APP")
        self.assertEqual(p[33:41], bytes.fromhex("0002000000000000"))
        self.assertEqual(p[41:49], bytes.fromhex("051c000000000000"))
        self.assertFalse(any(p[49:]))

    def test_reply_frame_addressing(self):
        req = duml.decode(probe(seq=0x1234))
        rsp = ir.build_reply(req)
        self.assertTrue(duml.is_reply_to(rsp, req))
        self.assertEqual((rsp.ack_type, rsp.response), (0, True))
        self.assertEqual(duml.encode(rsp)[8], 0x80)

    def test_record_validation(self):
        self.assertIsNone(ir.goggles_record_ok(OBSERVED_RECORD))
        bad_name = b"ZV902".ljust(32, b"\0") + OBSERVED_RECORD[32:]
        self.assertIn("name", ir.goggles_record_ok(bad_name))
        bad_field = OBSERVED_RECORD[:40] + bytes(8) + OBSERVED_RECORD[48:]
        self.assertIn("fields", ir.goggles_record_ok(bad_field))
        self.assertIn("length", ir.goggles_record_ok(OBSERVED_RECORD[:63]))
        self.assertIn("tail", ir.goggles_record_ok(OBSERVED_RECORD[:63] + b"\x01"))

    def test_plan_bounds(self):
        for kw in ({"listen_s": 6}, {"probe_wait_s": 4}, {"reply_timeout_s": 3}):
            with self.assertRaises(ValueError):
                ir.Plan(**kw)


class RunTests(unittest.TestCase):
    def test_progression_to_00_82_is_observed(self):
        clock = FakeClock()
        g = goggles(clock, after_hb=probe(), after_reply=followup_82())
        res = run(g, clock)
        self.assertEqual(res.status, "completed")
        self.assertEqual(res.usb_writes, 2)
        self.assertEqual([f.cmd for f in g.written], ["00/00", "00/81"])
        sent = g.written[1]
        self.assertTrue(sent.response)
        self.assertEqual(sent.seq, 717)
        obs = observation(res)
        self.assertEqual(obs["00_82_after_reply"], 1)
        self.assertIn("28/5->10/1 00/82 req ack2", obs["new_frame_kinds_after_reply"])

    def test_no_progression_is_reported_not_retried(self):
        clock = FakeClock()
        g = goggles(clock, after_hb=probe())
        res = run(g, clock)
        self.assertEqual(res.status, "completed")
        self.assertEqual(res.usb_writes, 2)
        self.assertEqual(observation(res)["00_82_after_reply"], 0)

    def test_00_82_is_never_answered(self):
        clock = FakeClock()
        g = goggles(clock, after_hb=probe(), after_reply=followup_82() * 5)
        res = run(g, clock)
        self.assertEqual(res.usb_writes, 2)

    def test_no_probe_means_no_reply(self):
        clock = FakeClock()
        g = goggles(clock, unsolicited=bytes.fromhex(G2_STATUS_PUSH))
        res = run(g, clock)
        self.assertEqual(res.stop_reason, "no_00_81_probe")
        self.assertEqual(res.usb_writes, 1)
        self.assertFalse(observation(res)["reply_sent"])

    def test_unexpected_record_means_no_reply(self):
        clock = FakeClock()
        rec = b"ZV902".ljust(32, b"\0") + OBSERVED_RECORD[32:]
        g = goggles(clock, after_hb=probe(record=rec))
        res = run(g, clock)
        self.assertTrue(res.stop_reason.startswith("unexpected_record"))
        self.assertEqual(res.usb_writes, 1)

    def test_probe_without_ack_request_means_no_reply(self):
        clock = FakeClock()
        g = goggles(clock, after_hb=probe(ack=0))
        res = run(g, clock)
        self.assertEqual(res.stop_reason, "probe_ack_type_0")
        self.assertEqual(res.usb_writes, 1)

    def test_probe_from_other_module_ignored(self):
        clock = FakeClock()
        g = goggles(clock, after_hb=probe(src=(28, 4)))
        res = run(g, clock)
        self.assertEqual(res.stop_reason, "no_00_81_probe")

    def test_no_heartbeat_reply_stops(self):
        clock = FakeClock()
        g = FakeGoggles(clock, replies={})
        res = run(g, clock)
        self.assertEqual(res.stop_reason, "no_reply_heartbeat")
        self.assertEqual(res.usb_writes, 1)

    def test_rate_limit_and_cap(self):
        clock = FakeClock()
        g = goggles(clock, after_hb=probe(), after_reply=bytes.fromhex(G2_STATUS_PUSH) * 50000)
        res = run(g, clock, listen_s=5.0)
        gap = res.exchanges[2]["sent_at_s"] - res.exchanges[0]["sent_at_s"]
        self.assertGreaterEqual(gap, 0.5)
        self.assertLessEqual(res.duration_s, 10.1)


class CliTests(unittest.TestCase):
    def test_dry_run(self):
        out, err = io.StringIO(), io.StringIO()
        self.assertEqual(cli.main(["identity-reply"], out=out, err=err), cli.EXIT_OK)
        doc = json.loads(out.getvalue())
        self.assertEqual((doc["status"], doc["usb_writes"]), ("dry_run", 0))
        self.assertEqual(doc["plan"]["writes"][0]["hex"], "551304032a1c0000400000000020000000b5b2")

    def test_execute_refused_on_conflict(self):
        args = hs_args(execute=True, listen=4.0)
        args.command = "identity-reply"
        out, err = io.StringIO(), io.StringIO()

        def factory(_):
            raise AssertionError("must not open USB")
        code = cli.run_handshake(args, out, err, transport_factory=factory,
                                 conflict_check=lambda: ["123 DJIService"])
        self.assertEqual(code, cli.EXIT_REFUSED)


if __name__ == "__main__":
    unittest.main()
