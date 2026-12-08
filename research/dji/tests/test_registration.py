# SPDX-License-Identifier: GPL-2.0-or-later
import io
import json
import unittest

from fpv_probe import cli, duml, registration as rg

from test_duml import G2_HEARTBEAT_RSP, G2_STATUS_PUSH
from test_handshake import FakeClock, FakeGoggles
from test_identity_reply import OBSERVED_RECORD, followup_82, probe

A = duml.addr


def rsp(req, payload, src=None):
    return duml.encode(duml.Frame(src if src is not None else req.dst, req.src, req.seq, req.cmd_set,
                                  req.cmd_id, payload, response=True, ack_type=2))


class RegFake(FakeGoggles):
    """Scripted G2 following the mobile sequence; knobs change individual steps."""

    def __init__(self, clock, register_reply=rg.REGISTER_ACCEPTED, version_reply=bytes.fromhex("1d000000"),
                 send_82=True, after_version=b"", probe_record=OBSERVED_RECORD):
        super().__init__(clock, replies={})
        self.register_reply, self.version_reply = register_reply, version_reply
        self.send_82, self.after_version, self.probe_record = send_82, after_version, probe_record

    def write(self, data, timeout_ms):
        f = duml.decode(data)
        self.written.append(f)
        if f.cmd == "00/00" and not f.response:
            self.queue += bytes.fromhex(G2_HEARTBEAT_RSP) + probe(record=self.probe_record)
        elif f.cmd == "00/81" and f.response and self.send_82:
            self.queue += followup_82()
        elif f.cmd == "00/88" and not f.response:
            if f.payload[0] == 0x17 and self.register_reply is not None:
                self.queue += rsp(f, self.register_reply)
            elif f.payload[0] == 0x1D and self.version_reply is not None:
                self.queue += rsp(f, self.version_reply) + self.after_version
        return len(data)


def hb19(seq):
    return duml.encode(duml.Frame(A(28, 1), A(10, 1), seq, 0x00, 0x88, rg.APP_HEARTBEAT_REQ, ack_type=2))


def fake_video():
    # Synthetic bytes shaped like LogicLink-wrapped Annex-B. NOT real video.
    sps = b"\x00\x00\x00\x01\x67" + bytes(20)
    idr = b"\x00\x00\x00\x01\x65" + bytes(300)
    pl = sps + idr
    return b"\x55\xcc\x4a\x57" + len(pl).to_bytes(4, "little") + pl


def run(g, clock, listen=3.0):
    return rg.run(g, rg.Plan(listen_s=listen), clock=clock, sleep=clock.sleep)


def obs(res):
    return [e for e in res.exchanges if e["name"] == "observation"][-1]


class PlanTests(unittest.TestCase):
    def test_payloads_are_g2_capture_bytes(self):
        _, reg, ver = rg.Plan().own_requests()
        self.assertEqual(reg.payload.hex(), "1700002300415050000000000002")
        self.assertEqual(ver.payload.hex(), "1d000100000000010600312e31352e")
        self.assertEqual((reg.src, reg.dst, reg.ack_type), (A(10, 1), A(28, 1), 2))

    def test_bounds(self):
        with self.assertRaises(ValueError):
            rg.Plan(listen_s=16)

    def test_responder_only_answers_three_kinds(self):
        self.assertIsNotNone(rg.responder_reply(duml.decode(hb19(5))))
        other = duml.Frame(A(28, 1), A(10, 1), 9, 0x00, 0x88, b"\x20\x00", ack_type=2)
        self.assertIsNone(rg.responder_reply(other))
        no_ack = duml.Frame(A(28, 1), A(10, 1), 9, 0x00, 0x88, rg.APP_HEARTBEAT_REQ, ack_type=0)
        self.assertIsNone(rg.responder_reply(no_ack))
        camera = duml.Frame(A(1, 0), A(10, 1), 9, 0x02, 0x80, b"\x00", ack_type=2)
        self.assertIsNone(rg.responder_reply(camera))
        r = rg.responder_reply(duml.decode(hb19(5)))
        self.assertEqual((r.payload, r.ack_type, r.response, r.seq), (rg.APP_HEARTBEAT_RSP, 0, True, 5))


class RunTests(unittest.TestCase):
    def test_full_sequence_with_heartbeats_and_fake_video(self):
        clock = FakeClock()
        g = RegFake(clock, after_version=hb19(100) + fake_video() * 3 + hb19(101))
        res = run(g, clock)
        self.assertEqual(res.status, "completed", res.stop_reason)
        cmds = [(f.cmd, f.response) for f in g.written]
        self.assertEqual(cmds, [("00/00", False), ("00/81", True), ("00/82", True), ("00/88", False),
                                ("00/88", False), ("00/88", True), ("00/88", True)])
        o = obs(res)
        self.assertEqual(o["answered_goggles_requests"], {"answer 00/81": 1, "answer 00/82": 1, "answer 00/88": 2})
        self.assertEqual(o["video_scan"]["logiclink_video_headers"], 3)
        self.assertEqual(o["video_scan"]["nal_types"], {7: 3, 5: 3})
        self.assertGreater(o["non_duml_bytes"], 0)

    def test_register_rejected_stops_before_version(self):
        clock = FakeClock()
        g = RegFake(clock, register_reply=b"\xe0")
        res = run(g, clock)
        self.assertEqual(res.stop_reason, "register_not_accepted:e0")
        self.assertEqual(sum(1 for f in g.written if f.cmd == "00/88"), 1)

    def test_register_no_reply_stops(self):
        clock = FakeClock()
        res = run(RegFake(clock, register_reply=None), clock)
        self.assertEqual(res.stop_reason, "register_no_or_mismatched_reply")

    def test_version_unexpected_stops(self):
        clock = FakeClock()
        res = run(RegFake(clock, version_reply=b"\xd6"), clock)
        self.assertEqual(res.stop_reason, "version_unexpected:d6")

    def test_no_00_82_means_no_registration(self):
        clock = FakeClock()
        g = RegFake(clock, send_82=False)
        res = run(g, clock)
        self.assertEqual(res.stop_reason, "no_00_82")
        self.assertFalse(any(f.cmd == "00/88" for f in g.written))

    def test_unexpected_probe_means_no_writes_beyond_heartbeat(self):
        clock = FakeClock()
        rec = b"ZV902".ljust(32, b"\0") + OBSERVED_RECORD[32:]
        g = RegFake(clock, probe_record=rec)
        res = run(g, clock)
        self.assertEqual(res.stop_reason, "no_valid_00_81")
        self.assertEqual(len(g.written), 1)

    def test_write_budget_and_cap(self):
        clock = FakeClock()
        g = RegFake(clock, after_version=b"".join(hb19(200 + i) for i in range(500)))
        res = run(g, clock, listen=15.0)
        self.assertLessEqual(res.usb_writes, rg.MAX_WRITES)
        self.assertLessEqual(res.duration_s, rg.HARD_CAP_S + 0.5)

    def test_write_gaps(self):
        clock = FakeClock()
        g = RegFake(clock, after_version=hb19(300) + hb19(301))
        res = run(g, clock)
        own = [e["sent_at_s"] for e in res.exchanges if "sent_at_s" in e]
        self.assertTrue(all(b - a >= rg.MIN_OWN_REQUEST_GAP_S - 1e-9 for a, b in zip(own, own[1:])))

    def test_status_pushes_only_counted(self):
        clock = FakeClock()
        g = RegFake(clock, after_version=bytes.fromhex(G2_STATUS_PUSH) * 5)
        res = run(g, clock)
        self.assertEqual(res.unsolicited["14/0->10/1 09/43 req ack0"], 5)
        self.assertNotIn("answer 09/43", obs(res)["answered_goggles_requests"])


class CliTests(unittest.TestCase):
    def test_dry_run(self):
        out, err = io.StringIO(), io.StringIO()
        self.assertEqual(cli.main(["register"], out=out, err=err), cli.EXIT_OK)
        doc = json.loads(out.getvalue())
        self.assertEqual((doc["status"], doc["usb_writes"]), ("dry_run", 0))
        self.assertEqual([r["name"] for r in doc["plan"]["own_requests"]], ["heartbeat", "register", "version"])


if __name__ == "__main__":
    unittest.main()


class B2Tests(unittest.TestCase):
    def test_continue_after_version_reject_listens_and_answers_heartbeats(self):
        clock = FakeClock()
        g = RegFake(clock, version_reply=b"\xe3", after_version=hb19(50))
        res = rg.run(g, rg.Plan(listen_s=3.0, continue_after_version_reject=True),
                                 clock=clock, sleep=clock.sleep)
        self.assertEqual(res.status, "completed_after_version_reject")
        ver = [e for e in res.exchanges if e["name"] == "version"][0]
        self.assertEqual(ver["continued_despite"], "version_unexpected:e3")
        self.assertEqual(obs(res)["answered_goggles_requests"].get("answer 00/88"), 1)
        own = [f for f in g.written if not f.response]
        self.assertEqual([f.cmd for f in own], ["00/00", "00/88", "00/88"])  # no new own requests

    def test_default_still_stops(self):
        clock = FakeClock()
        res = run(RegFake(clock, version_reply=b"\xe3"), clock)
        self.assertEqual(res.stop_reason, "version_unexpected:e3")

    def test_register_reject_still_stops_with_flag(self):
        clock = FakeClock()
        g = RegFake(clock, register_reply=b"\xe0")
        res = rg.run(g, rg.Plan(listen_s=3.0, continue_after_version_reject=True), clock=clock, sleep=clock.sleep)
        self.assertEqual(res.stop_reason, "register_not_accepted:e0")

    def test_cli_exit_ok_for_completed_variant(self):
        import argparse
        args = argparse.Namespace(command="register", execute=True, libusb=None, bus=None, address=None,
                                  seq_start=0, listen=1.0, raw_out=None, compact=True,
                                  continue_after_version_reject=True)
        out, err = io.StringIO(), io.StringIO()

        def factory(_):
            return RegFake(FakeClock(), version_reply=b"\xe3")
        code = cli.run_handshake(args, out, err, transport_factory=factory, conflict_check=lambda: [])
        self.assertEqual(code, cli.EXIT_OK)


class VersionVariantTests(unittest.TestCase):
    def test_third_eye_payload_matches_documented_bytes(self):
        _, _, ver = rg.Plan(version_variant="third-eye-g3").own_requests()
        self.assertEqual(ver.payload.hex(), "1d000100000000010700312e32312e31")
        self.assertEqual(ver.payload[10:], b"1.21.1")
        self.assertEqual(int.from_bytes(ver.payload[8:10], "little"), len(b"1.21.1") + 1)

    def test_only_documented_variants(self):
        with self.assertRaises(ValueError):
            rg.Plan(version_variant="9.99.9")

    def test_other_frames_unchanged(self):
        a, b = rg.Plan().own_requests(), rg.Plan(version_variant="third-eye-g3").own_requests()
        self.assertEqual([duml.encode(f) for f in a[:2]], [duml.encode(f) for f in b[:2]])

    def test_accepted_version_completes_normally(self):
        clock = FakeClock()
        g = RegFake(clock, version_reply=bytes.fromhex("1d000000"), after_version=fake_video())
        res = rg.run(g, rg.Plan(listen_s=2.0, version_variant="third-eye-g3"), clock=clock, sleep=clock.sleep)
        self.assertEqual(res.status, "completed")
        self.assertEqual(obs(res)["video_scan"]["logiclink_video_headers"], 1)


class AppSourceTests(unittest.TestCase):
    def test_only_register_and_version_change_sender(self):
        hb, reg, ver = rg.Plan(app_source="2/0", version_variant="third-eye-g3").own_requests()
        self.assertEqual(hb.src, A(10, 1))
        self.assertEqual((reg.src, ver.src), (A(2, 0), A(2, 0)))
        self.assertEqual(reg.payload, rg.REGISTER_PAYLOAD)

    def test_full_run_from_2_0_answers_heartbeats_to_2_0(self):
        clock = FakeClock()
        hb_to_app = duml.encode(duml.Frame(A(28, 1), A(2, 0), 400, 0x00, 0x88, rg.APP_HEARTBEAT_REQ, ack_type=2))
        g = RegFake(clock, after_version=hb_to_app)
        res = rg.run(g, rg.Plan(listen_s=2.0, app_source="2/0"), clock=clock, sleep=clock.sleep)
        self.assertEqual(res.status, "completed", res.stop_reason)
        answers = [f for f in g.written if f.response and f.cmd == "00/88"]
        self.assertEqual([(f.src, f.dst) for f in answers], [(A(2, 0), A(28, 1))])
        idr = [f for f in g.written if f.response and f.cmd == "00/81"]
        self.assertEqual(idr[0].src, A(10, 1))

    def test_no_reply_to_2_0_stops(self):
        clock = FakeClock()
        res = rg.run(RegFake(clock, register_reply=None), rg.Plan(listen_s=2.0, app_source="2/0"),
                     clock=clock, sleep=clock.sleep)
        self.assertEqual(res.stop_reason, "register_no_or_mismatched_reply")

    def test_invalid_source_rejected(self):
        with self.assertRaises(ValueError):
            rg.Plan(app_source="3/0")
