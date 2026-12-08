# SPDX-License-Identifier: GPL-2.0-or-later
import argparse
import io
import json
import queue
import struct
import threading
import time
import unittest

from fpv_probe import cli, rndis as R, rndis_usb as RU


# ------------------------------------------------------------------ pure codec
class RndisCodecTests(unittest.TestCase):
    def test_message_lengths(self):
        self.assertEqual(len(R.build_initialize(1)), 24)
        self.assertEqual(len(R.build_query(1, R.OID_802_3_CURRENT_ADDRESS)), 28)
        self.assertEqual(len(R.build_set_u32(1, R.OID_GEN_CURRENT_PACKET_FILTER, 9)), 32)
        self.assertEqual(len(R.build_keepalive(1)), 12)
        self.assertEqual(len(R.build_halt(1)), 12)

    def test_completion_parsing(self):
        ok = struct.pack("<IIII", R.SET_MSG | R.COMPLETION_BIT, 16, 7, 0)
        c = R.parse_control_response(ok + b"\xaa" * 8)  # trailing bytes beyond MessageLength ignored
        self.assertEqual((c.request_id, c.status, len(c.raw)), (7, 0, 16))
        self.assertIsNone(R.parse_control_response(struct.pack("<II", R.INDICATE_STATUS_MSG, 20) + bytes(12)))
        self.assertIsNone(R.parse_control_response(b"\x00\x00"))
        with self.assertRaises(R.RndisError):
            R.parse_control_response(struct.pack("<II", R.SET_MSG | R.COMPLETION_BIT, 400) + bytes(8))
        with self.assertRaises(R.RndisError):
            R.parse_control_response(struct.pack("<IIII", R.SET_MSG, 16, 1, 0))

    def test_query_payload_bounds(self):
        mac = b"\x02\x11\x22\x33\x44\x55"
        good = struct.pack("<IIIIII", R.QUERY_MSG | R.COMPLETION_BIT, 30, 1, 0, 6, 16) + mac
        self.assertEqual(R.query_payload(R.parse_control_response(good)), mac)
        bad = struct.pack("<IIIIII", R.QUERY_MSG | R.COMPLETION_BIT, 30, 1, 0, 60, 16) + mac
        with self.assertRaises(R.RndisError):
            R.query_payload(R.parse_control_response(bad))

    def test_packet_wrap_unwrap_and_termination_byte(self):
        f1, f2 = b"\x01" * 60, b"\x02" * 100
        blob = R.wrap_packet(f1) + R.wrap_packet(f2)
        self.assertEqual(R.unwrap_packets(blob), [f1, f2])
        exact = R.wrap_packet(b"\x03" * (512 - 44))
        self.assertEqual(len(exact), 512)
        self.assertEqual(R.unwrap_packets(exact + b"\x8a"), [b"\x03" * 468])
        with self.assertRaises(R.RndisError):
            R.unwrap_packets(R.wrap_packet(f1) + b"\x01\x02")  # not on a packet boundary
        bad = bytearray(R.wrap_packet(f1))
        struct.pack_into("<I", bad, 12, 999)
        with self.assertRaises(R.RndisError):
            R.unwrap_packets(bytes(bad))
        with self.assertRaises(R.RndisError):
            R.unwrap_packets(struct.pack("<II", 2, 44) + bytes(36))

    def test_ipv4_udp_roundtrip_and_checksum(self):
        dgram = R.ipv4_udp(R.ip("192.168.60.1"), R.ip("192.168.60.2"), 12346, 9003, b"hello", 5)
        pkt = R.parse_ipv4(dgram)
        self.assertEqual((pkt.proto, pkt.fragmented), (17, False))
        self.assertEqual(R.parse_udp(pkt.payload), (12346, 9003, b"hello"))
        broken = bytearray(dgram)
        broken[8] ^= 1  # TTL
        with self.assertRaises(ValueError):
            R.parse_ipv4(bytes(broken))

    def test_arp(self):
        body = R.arp(1, b"\x02" * 6, R.ip("192.168.60.2"), b"\0" * 6, R.ip("192.168.60.1"))
        a = R.parse_arp(body)
        self.assertEqual((a.op, a.tpa), (1, R.ip("192.168.60.1")))
        with self.assertRaises(ValueError):
            R.parse_arp(body[:20])


class DjiSessionCodecTests(unittest.TestCase):
    def test_documented_handshake_example(self):
        # Evols PROTOCOL.md "Handshake (type 0)", session DD3A seed E9D0.
        ref = ("30803add00000057d0e964006400c005140000640000019001c005140000640014006400"
               "c00514000064000101040102")
        self.assertEqual(R.build_handshake(0xDD3A, 0xE9D0).hex(), ref)

    def test_parse_rejects_bad_xor_length_session(self):
        pkt = R.dji_packet(0x1234, 1, bytes(16))
        self.assertEqual(R.parse_dji(pkt, 0x1234).kind, 1)
        for mutate in (lambda b: b.__setitem__(7, b[7] ^ 1), lambda b: b.__setitem__(0, 0x10)):
            b = bytearray(pkt)
            mutate(b)
            with self.assertRaises(R.SessionError):
                R.parse_dji(bytes(b), 0x1234)
        with self.assertRaises(R.SessionError):
            R.parse_dji(pkt, 0x9999)
        with self.assertRaises(R.SessionError):
            R.parse_dji(R.dji_packet(0x1234, 2, bytes(4)), 0x1234)

    def test_ack_is_30_bytes_with_empty_lists(self):
        v, c = R.ReceiveWindow(0x1000), R.ReceiveWindow(0x1000)
        self.assertEqual(len(R.build_ack(1, 6, v, c, 0x1000)), 30)
        with self.assertRaises(R.SessionError):
            R.build_ack(1, 2, v, c, 0)

    def test_window_missing_list_in_order(self):
        w = R.ReceiveWindow(0x0000)
        w.observe(0x0008, 0)
        w.observe(0x0020, 0)  # 0x10, 0x18 missing
        start, end, n = struct.unpack_from("<HHH", w.encode())
        self.assertEqual((start, end, n), (0x0008, 0x0020, 2))
        self.assertEqual(struct.unpack_from("<HH", w.encode(), 6), (0x0010, 0x0018))

    def test_window_wraps(self):
        w = R.ReceiveWindow(0xFFF8)
        w.observe(0x0000, 0xFFF8)
        self.assertEqual(w.start, 0x0000)

    def test_video_fragment_bits_and_reassembly(self):
        def frag(seq, part, count, data):
            p = struct.pack("<HHHH", 0, 0, 0, 0) + bytes([7, (count & 0x7F) | ((part & 1) << 7), part >> 1, 0]) + data
            return R.parse_video(R.DjiPacket(1, seq, 2, p))
        r = R.Reassembler()
        a, b = frag(0x0108, 0, 2, b"\x00\x00\x00\x01\x67AA"), frag(0x0110, 1, 2, b"BB")
        self.assertEqual(a.generation, b.generation)
        self.assertIsNone(r.add(a, 0.0))
        self.assertEqual(r.add(b, 0.1), b"\x00\x00\x00\x01\x67AABB")
        with self.assertRaises(R.SessionError):
            R.parse_video(R.DjiPacket(1, 0, 2, bytes(9) + b"\x02\x01\x00"))  # part 2 >= count 2
        r.add(frag(0x0200, 0, 3, b"x"), 0.0)
        r.expire(1.0)
        self.assertEqual(r.dropped, 1)


# ------------------------------------------------------------------ simulated goggles
class Timeout(Exception):
    pass


class FakeCore:
    USBTimeoutError = Timeout


class FakeUtil:
    def __init__(self):
        self.claimed, self.released = [], []

    def claim_interface(self, dev, intf):
        self.claimed.append(intf)

    def release_interface(self, dev, intf):
        self.released.append(intf)


GOGGLES_MAC = b"\x02\xee\x4b\x00\x00\x02"
HOST_MAC = b"\x02\xee\x4b\x00\x00\x01"


class FakeGogglesRndis:
    """mode: 'video' | 'state_only' | 'unreachable' | 'silent' | 'no_arp' | 'set_fails'."""

    def __init__(self, mode="video"):
        self.mode = mode
        self.ctrl_log = []
        self.responses = queue.Queue()
        self.bulk_in = queue.Queue()
        self.session = None
        self.seq = 0x0100
        self.acks = 0
        self.handshakes = 0
        self.lock = threading.Lock()
        self.unit_id = 0

    # control endpoint
    def ctrl_transfer(self, bm, req, value, index, data_or_len, timeout=None):
        self.ctrl_log.append((bm, req, value, index))
        assert (bm, req) in ((0x21, 0x00), (0xA1, 0x01)), (bm, req)
        assert index == 0
        if bm == 0x21:
            msg = bytes(data_or_len)
            kind, length, rid = struct.unpack_from("<III", msg)
            if kind == R.HALT_MSG:
                return len(msg)
            if kind == R.INITIALIZE_MSG:
                body = struct.pack("<IIIIIIIII", 1, 0, 0, 0, 1, 1580, 0, 0, 0)
                self._complete(kind, rid, 0, body)
            elif kind == R.QUERY_MSG:
                oid = struct.unpack_from("<I", msg, 12)[0]
                val = HOST_MAC if oid == R.OID_802_3_CURRENT_ADDRESS else struct.pack("<I", 1500)
                self.responses.put(struct.pack("<II", R.INDICATE_STATUS_MSG, 20) + bytes(12))  # noise
                self._complete(kind, rid, 0, struct.pack("<II", len(val), 16) + val)
            elif kind == R.SET_MSG:
                self._complete(kind, rid, 0xC0000001 if self.mode == "set_fails" else 0, b"")
            elif kind == R.KEEPALIVE_MSG:
                self._complete(kind, rid, 0, b"")
            return len(msg)
        try:
            return self.responses.get_nowait()
        except queue.Empty:
            return b""

    def _complete(self, kind, rid, status, body):
        msg = struct.pack("<IIII", kind | R.COMPLETION_BIT, 16 + len(body), rid, status) + body
        self.responses.put(msg)

    # bulk / interrupt
    def read(self, ep, size, timeout):
        if ep == RU.EP_NOTIFY:
            raise Timeout()
        assert ep == RU.EP_IN
        try:
            return self.bulk_in.get(timeout=timeout / 1000)
        except queue.Empty:
            raise Timeout()

    def write(self, ep, data, timeout):
        assert ep == RU.EP_OUT
        frames = R.unwrap_packets(bytes(data))
        for f in frames:
            self._on_frame(f)
        return len(data)

    def _send(self, frame):
        self.bulk_in.put(R.wrap_packet(frame))

    def _udp_out(self, payload):
        dg = R.ipv4_udp(R.ip("192.168.60.2"), R.ip("192.168.60.1"), 9003, 12346, payload, 1)
        self._send(R.ethernet(HOST_MAC, GOGGLES_MAC, R.ETH_IPV4, dg))

    def _on_frame(self, frame):
        eth = R.parse_ethernet(frame)
        if eth.ethertype == R.ETH_ARP:
            a = R.parse_arp(eth.body)
            if a.op == 1 and a.tpa == R.ip("192.168.60.2") and self.mode != "no_arp":
                self._send(R.ethernet(a.sha, GOGGLES_MAC, R.ETH_ARP,
                                      R.arp(2, GOGGLES_MAC, R.ip("192.168.60.2"), a.sha, a.spa)))
                # also ask who-has the host, to exercise our ARP reply path
                self._send(R.ethernet(R.BROADCAST, GOGGLES_MAC, R.ETH_ARP,
                                      R.arp(1, GOGGLES_MAC, R.ip("192.168.60.2"), b"\0" * 6, R.ip("192.168.60.1"))))
            return
        pkt = R.parse_ipv4(eth.body)
        sport, dport, payload = R.parse_udp(pkt.payload)
        assert (sport, dport) == (12346, 9003)
        length, session, seq, kind, _ = struct.unpack_from("<HHHBB", payload)
        if kind == 0:
            self.handshakes += 1
            if self.mode == "silent":
                return
            if self.mode == "unreachable":
                icmp = bytes([3, 3, 0, 0]) + bytes(4) + eth.body[:28]
                hdr = struct.pack("!BBHHHBBH4s4s", 0x45, 0, 20 + len(icmp), 1, 0, 64, 1, 0,
                                  R.ip("192.168.60.2"), R.ip("192.168.60.1"))
                hdr = hdr[:10] + struct.pack("!H", R.ipv4_checksum(hdr)) + hdr[12:]
                self._send(R.ethernet(HOST_MAC, GOGGLES_MAC, R.ETH_IPV4, hdr + icmp))
                return
            self.session = session
            self._udp_out(R.dji_packet(session, 0, b"\x01"))  # observed 9-byte reply
        elif kind in (4, 6):
            self.acks += 1
            with self.lock:
                self._udp_out(R.dji_packet(self.session, 1, struct.pack("<HHHHHHHH", self.seq, 0, 0, 0, 0, 0, 0, 0)))
                if self.mode == "video" and self.acks % 3 == 1:
                    self._emit_unit()

    def _emit_unit(self):
        data = [b"\x00\x00\x00\x01\x67" + bytes(10) + b"\x00\x00\x00\x01\x68" + bytes(4), b"\x00\x00\x00\x01\x65" + bytes(200)]
        for part in range(2):
            self.seq = (self.seq + 8) & 0xFFFF
            p = struct.pack("<HHHH", (self.seq - 8) & 0xFFFF, self.seq, 0, 0) + bytes(
                [self.unit_id & 0xFF, 2 | ((part & 1) << 7), part >> 1, 0]) + data[part]
            self._udp_out(R.dji_packet(self.session, 2, p, sequence=self.seq))
        self.unit_id += 1


def make_link(dev):
    util = FakeUtil()
    link = RU.RndisLink(dev, util, FakeCore, read_timeout_ms=20)
    link.open()
    return link, util


class R1RunTests(unittest.TestCase):
    def test_r1a_link_arp_and_cleanup(self):
        dev = FakeGogglesRndis("video")
        link, util = make_link(dev)
        res = RU.run(link, "a", listen_s=1.0)
        link.close()
        self.assertEqual(res.status, "completed", res.stop_reason)
        self.assertEqual(res.init["mtu"], 1500)
        self.assertTrue(res.arp["goggles_mac_seen"])
        self.assertEqual(res.arp["replies_sent"], 1)
        self.assertEqual(util.claimed, [0, 1])
        self.assertEqual(sorted(util.released), [0, 1])
        self.assertTrue(all(k in ((0x21, 0), (0xA1, 1)) for k in {(b, r) for b, r, _, _ in dev.ctrl_log}))
        self.assertEqual(dev.handshakes, 0)  # R1a never touches UDP 9003

    def test_r1a_no_arp(self):
        link, _ = make_link(FakeGogglesRndis("no_arp"))
        res = RU.run(link, "a", listen_s=0.5)
        link.close()
        self.assertEqual(res.stop_reason, "no_arp_from_192.168.60.2")
        self.assertEqual(res.arp["requests_sent"], 3)

    def test_r1b_video(self):
        dev = FakeGogglesRndis("video")
        link, _ = make_link(dev)
        units = []
        res = RU.run(link, "b", listen_s=1.0, h264_sink=units.append)
        link.close()
        self.assertEqual(res.status, "completed", res.stop_reason)
        self.assertTrue(res.session["connected"])
        self.assertEqual(res.session["first_reply_len"], 9)
        self.assertEqual(res.session["handshakes_sent"], 1)
        self.assertGreater(res.session["complete_units"], 0)
        self.assertIn(7, res.session["nal_types_seen"])
        self.assertTrue(units and units[0].startswith(b"\x00\x00\x00\x01\x67"))
        self.assertGreater(res.session["acks_sent"], 0)
        # Periodic type-6 ACKs are capped at 60/s; boundary ACKs add at most 2 per unit.
        # The run window is <= 1 s handshake wait + 1 s listen.
        bound = 60 * (res.duration_s + 0.1) + 2 * (res.session["complete_units"] + res.session["incomplete_units_dropped"] + 1)
        self.assertLessEqual(res.session["acks_sent"], bound)

    def test_r1b_state_only_is_not_video(self):
        link, _ = make_link(FakeGogglesRndis("state_only"))
        res = RU.run(link, "b", listen_s=1.0)
        link.close()
        self.assertTrue(res.session["connected"])
        self.assertEqual(res.session["video_fragments"], 0)
        self.assertEqual(res.session["complete_units"], 0)
        self.assertIn("1", res.session["type_counts"])

    def test_r1b_unreachable(self):
        dev = FakeGogglesRndis("unreachable")
        link, _ = make_link(dev)
        res = RU.run(link, "b", listen_s=1.0)
        link.close()
        self.assertEqual(res.stop_reason, "icmp_port_unreachable")
        self.assertEqual(dev.handshakes, 1)

    def test_r1b_silent_three_handshakes_max(self):
        dev = FakeGogglesRndis("silent")
        link, _ = make_link(dev)
        res = RU.run(link, "b", listen_s=1.0)
        link.close()
        self.assertEqual(res.stop_reason, "no_session_reply_after_3_handshakes")
        self.assertEqual(dev.handshakes, 3)

    def test_rndis_failure_stops_and_releases(self):
        dev = FakeGogglesRndis("set_fails")
        link, util = make_link(dev)
        res = RU.run(link, "a", listen_s=1.0)
        link.close()
        self.assertTrue(res.stop_reason.startswith("rndis_error"))
        self.assertEqual(sorted(util.released), [0, 1])
        halts = [1 for b, r, _, _ in dev.ctrl_log if (b, r) == (0x21, 0)]
        self.assertGreaterEqual(len(halts), 2)  # init + ... + halt


class RndisCliTests(unittest.TestCase):
    def args(self, **kw):
        base = dict(command="rndis", stage="a", execute=False, libusb=None, bus=None, address=None,
                    listen=1.0, h264_out=None, compact=True)
        base.update(kw)
        return argparse.Namespace(**base)

    def call(self, args, factory=None, conflicts=()):
        out, err = io.StringIO(), io.StringIO()
        code = cli.run_rndis(args, out, err, link_factory=factory, conflict_check=lambda: list(conflicts))
        return code, json.loads(out.getvalue())

    def test_dry_run_no_usb(self):
        def factory(_):
            raise AssertionError("dry run must not open USB")
        for stage in ("a", "b"):
            code, doc = self.call(self.args(stage=stage), factory)
            self.assertEqual((code, doc["status"], doc["usb_writes"]), (cli.EXIT_OK, "dry_run", 0))
        self.assertIn("dji_session", doc["plan"])

    def test_refuses_with_conflict_and_bad_listen(self):
        code, doc = self.call(self.args(execute=True), lambda a: 1 / 0, conflicts=["1 DJIService"])
        self.assertEqual(code, cli.EXIT_REFUSED)
        code, _ = self.call(self.args(listen=11.0))
        self.assertEqual(code, cli.EXIT_REFUSED)
        code, _ = self.call(self.args(stage="b", listen=16.0))
        self.assertEqual(code, cli.EXIT_REFUSED)

    def test_execute_with_fake(self):
        dev = FakeGogglesRndis("video")
        code, doc = self.call(self.args(execute=True, stage="a", listen=0.5), lambda a: make_link(dev)[0])
        self.assertEqual(code, cli.EXIT_OK)
        self.assertGreater(doc["usb_writes"], 0)
        self.assertIn("Not video success", doc["interpretation"])


if __name__ == "__main__":
    unittest.main()
