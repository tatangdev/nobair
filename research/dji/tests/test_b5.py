# SPDX-License-Identifier: GPL-2.0-or-later
import unittest

from fpv_probe import duml, registration as rg

from test_handshake import FakeClock
from test_phase1b_fixtures import OUR_REGISTER
from test_registration import RegFake, fake_video, hb19, obs, rsp

B5A_VERSION_FRAME = "551d04df2a3c02004000881d000100000000010700312e32312e34f7b2"
B5C_FRAME_0 = "552d04f22a28030040009902020000d507000000000013000d0063616d6361705f636f6d6d6f6e00000000ba3d"


class B5aTests(unittest.TestCase):
    def test_only_version_value_changes(self):
        base = rg.Plan(version_variant="third-eye-g3").own_requests()
        b5a = rg.Plan(version_variant="dji-fly-1.21.4").own_requests()
        self.assertEqual(duml.encode(b5a[1]).hex(), OUR_REGISTER)
        self.assertEqual(duml.encode(b5a[2]).hex(), B5A_VERSION_FRAME)
        a, b = base[2], b5a[2]
        self.assertEqual((a.src, a.dst, a.seq, a.ack_type, a.payload[:10]), (b.src, b.dst, b.seq, b.ack_type, b.payload[:10]))
        self.assertEqual(b.payload[10:], b"1.21.4")


class B5bTests(unittest.TestCase):
    def test_back_to_back_sends_version_without_waiting(self):
        clock = FakeClock()
        g = RegFake(clock, version_reply=b"\xe3")
        plan = rg.Plan(listen_s=2.0, version_variant="dji-fly-1.21.4", back_to_back=True,
                       continue_after_version_reject=True)
        res = rg.run(g, plan, clock=clock, sleep=clock.sleep)
        ver = [e for e in res.exchanges if e["name"] == "version"][0]
        self.assertLess(ver["gap_after_register_s"], 0.02)
        self.assertEqual(ver["reply_payload_hex"], "e3")
        self.assertEqual(res.status, "completed_after_version_reject")
        own_reqs = [f for f in g.written if not f.response]
        self.assertEqual([f.payload[:1].hex() for f in own_reqs if f.cmd == "00/88"], ["17", "1d"])

    def test_back_to_back_same_frames_as_b5a(self):
        a = rg.Plan(version_variant="dji-fly-1.21.4").own_requests()
        b = rg.Plan(version_variant="dji-fly-1.21.4", back_to_back=True).own_requests()
        self.assertEqual([duml.encode(f) for f in a], [duml.encode(f) for f in b])

    def test_back_to_back_register_rejected_stops(self):
        clock = FakeClock()
        res = rg.run(RegFake(clock, register_reply=b"\xe0"), rg.Plan(back_to_back=True), clock=clock, sleep=clock.sleep)
        self.assertEqual(res.stop_reason, "register_not_accepted:e0")

    def test_back_to_back_accepted_listens(self):
        clock = FakeClock()
        g = RegFake(clock, version_reply=bytes.fromhex("1d000000"), after_version=hb19(7) + fake_video())
        res = rg.run(g, rg.Plan(listen_s=2.0, back_to_back=True), clock=clock, sleep=clock.sleep)
        self.assertEqual(res.status, "completed")
        self.assertEqual(obs(res)["video_scan"]["logiclink_video_headers"], 1)


class CamcapFake(RegFake):
    def __init__(self, clock, camcap_reply=b"\x00", **kw):
        super().__init__(clock, version_reply=bytes.fromhex("1d000000"), **kw)
        self.camcap_reply = camcap_reply

    def write(self, data, timeout_ms):
        f = duml.decode(data)
        if f.cmd == "00/99" and not f.response:
            self.written.append(f)
            if self.camcap_reply is not None:
                self.queue += rsp(f, self.camcap_reply)
            return len(data)
        return super().write(data, timeout_ms)


class B5cTests(unittest.TestCase):
    def test_dry_run_frames(self):
        plan = rg.Plan(camcap=True)
        self.assertEqual(duml.encode(plan.camcap_frame(0)).hex(), B5C_FRAME_0)
        p = [plan.camcap_frame(i).payload for i in range(3)]
        self.assertEqual([x[4] for x in p], [0xD5, 0xD6, 0xD7])
        self.assertEqual({x[:4] + x[5:] for x in p}, {p[0][:4] + p[0][5:]})
        self.assertEqual(plan.max_writes(), rg.MAX_WRITES + 3)
        self.assertEqual(len(plan.describe()["camcap (B5c)"]["frames"]), 3)

    def test_three_sends_at_5s(self):
        clock = FakeClock()
        g = CamcapFake(clock)
        res = rg.run(g, rg.Plan(listen_s=15.0, camcap=True), clock=clock, sleep=clock.sleep)
        sends = [e for e in res.exchanges if e["name"].startswith("camcap_")]
        self.assertEqual(len(sends), 3)
        t = [e["sent_at_s"] for e in sends]
        self.assertTrue(all(4.9 <= b - a <= 5.6 for a, b in zip(t, t[1:])), t)
        self.assertTrue(all(f.dst == duml.addr(8, 1) and f.src == duml.addr(10, 1)
                            for f in g.written if f.cmd == "00/99"))

    def test_error_status_stops_further_sends(self):
        clock = FakeClock()
        res = rg.run(CamcapFake(clock, camcap_reply=b"\xe0"), rg.Plan(listen_s=15.0, camcap=True),
                     clock=clock, sleep=clock.sleep)
        sends = [e for e in res.exchanges if e["name"].startswith("camcap_")]
        self.assertEqual(len(sends), 1)
        self.assertEqual(sends[0]["camcap_stop"], "error_status:e0")

    def test_no_reply_stops_further_sends(self):
        clock = FakeClock()
        res = rg.run(CamcapFake(clock, camcap_reply=None), rg.Plan(listen_s=15.0, camcap=True),
                     clock=clock, sleep=clock.sleep)
        sends = [e for e in res.exchanges if e["name"].startswith("camcap_")]
        self.assertEqual(len(sends), 1)
        self.assertEqual(sends[0]["camcap_stop"], "no_or_mismatched_reply")

    def test_default_never_sends_camcap(self):
        clock = FakeClock()
        g = CamcapFake(clock)
        rg.run(g, rg.Plan(listen_s=6.0), clock=clock, sleep=clock.sleep)
        self.assertFalse(any(f.cmd == "00/99" for f in g.written))


if __name__ == "__main__":
    unittest.main()
