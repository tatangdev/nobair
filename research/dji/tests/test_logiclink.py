# SPDX-License-Identifier: GPL-2.0-or-later
import os
import struct
import unittest

from fpv_probe.logiclink import (PORT_APP_DUML, PORT_GOGGLES_DUML, PORT_VIDEO, Demuxer, encode)

# Header-shape reference vectors from pinned public sources (bytes only, no code):
#  - G2 video:   55 CC 4A 57 + u32le len   (o3-usb-decoder analysis/video_deframe.py:5-11)
#  - G2 control: 55 CC 30 75 + u32le len   (o3-usb-decoder poc/pi_endpoint/aoa_transport.py)
#  - N3 ports 22346/30000/22345            (samuelsadok/dji_protocol usb_mobile_protocol.md:119-127)
G2_VIDEO_HDR = bytes.fromhex("55cc4a57")
G2_CTRL_HDR = bytes.fromhex("55cc3075")
APP_CTRL_HDR = bytes.fromhex("55cc4957")

# Synthetic H.264-looking payloads (NOT real video).
SPS_LIKE = b"\x00\x00\x00\x01\x67" + bytes(range(16))
SLICE_LIKE = b"\x00\x00\x00\x01\x65" + bytes(200)


class PortInterpretationTests(unittest.TestCase):
    def test_magic_bytes_map_to_documented_ports(self):
        self.assertEqual(struct.unpack("<H", G2_VIDEO_HDR[2:])[0], PORT_VIDEO)
        self.assertEqual(PORT_VIDEO, 22346)
        self.assertEqual(struct.unpack("<H", G2_CTRL_HDR[2:])[0], PORT_GOGGLES_DUML)
        self.assertEqual(PORT_GOGGLES_DUML, 30000)
        self.assertEqual(struct.unpack("<H", APP_CTRL_HDR[2:])[0], PORT_APP_DUML)
        self.assertEqual(PORT_APP_DUML, 22345)

    def test_channel_version_reading_breaks_on_g2_control(self):
        # third-eye reads byte2=channel, byte3=version 0x57. That holds for
        # 4A 57 / 49 57 but not for the G2 goggles->app control header 30 75.
        self.assertEqual(G2_VIDEO_HDR[3], 0x57)
        self.assertNotEqual(G2_CTRL_HDR[3], 0x57)

    def test_u16_and_u32_length_readings_agree_below_64k(self):
        for n in (0, 1, 4096, 65465, 65535):
            hdr = G2_VIDEO_HDR + struct.pack("<I", n)
            self.assertEqual(struct.unpack_from("<I", hdr, 4)[0],
                             struct.unpack_from("<H", hdr, 4)[0])
            self.assertEqual(hdr[6:8], b"\x00\x00")


class DemuxTests(unittest.TestCase):
    def test_single_packet(self):
        d = Demuxer()
        pkts = d.feed(G2_VIDEO_HDR + struct.pack("<I", len(SPS_LIKE)) + SPS_LIKE)
        self.assertEqual([(p.port, p.payload) for p in pkts], [(PORT_VIDEO, SPS_LIKE)])

    def test_coalesced_packets_in_one_transfer(self):
        blob = encode(PORT_VIDEO, SPS_LIKE) + encode(PORT_GOGGLES_DUML, b"\x55\x0e") + encode(PORT_VIDEO, SLICE_LIKE)
        pkts = Demuxer().feed(blob)
        self.assertEqual([p.port for p in pkts], [PORT_VIDEO, PORT_GOGGLES_DUML, PORT_VIDEO])

    def test_split_at_every_offset(self):
        blob = encode(PORT_VIDEO, SLICE_LIKE) + encode(PORT_APP_DUML, b"x" * 13)
        for cut in range(1, len(blob)):
            d = Demuxer()
            pkts = d.feed(blob[:cut]) + d.feed(blob[cut:])
            self.assertEqual([p.payload for p in pkts], [SLICE_LIKE, b"x" * 13], cut)
            self.assertEqual(d.stats.skipped_bytes, 0)

    def test_byte_by_byte(self):
        blob = encode(PORT_VIDEO, SPS_LIKE) * 3
        d = Demuxer()
        got = []
        for b in blob:
            got += d.feed(bytes([b]))
        self.assertEqual(len(got), 3)

    def test_payload_containing_magic_not_resplit(self):
        payload = b"\x55\xcc\x4a\x57\xff\xff\xff\xff" * 4
        pkts = Demuxer().feed(encode(PORT_VIDEO, payload) + encode(PORT_VIDEO, SPS_LIKE))
        self.assertEqual([p.payload for p in pkts], [payload, SPS_LIKE])

    def test_garbage_and_zero_padding_resync(self):
        d = Demuxer()
        blob = b"\x00" * 7 + b"\x55\x12junk" + encode(PORT_VIDEO, SPS_LIKE) + b"\x00" * 5 + encode(PORT_VIDEO, SPS_LIKE)
        pkts = d.feed(blob)
        self.assertEqual(len(pkts), 2)
        self.assertEqual(d.stats.skipped_bytes, 7 + 6 + 5)

    def test_unknown_port_is_not_trusted(self):
        d = Demuxer()
        pkts = d.feed(b"\x55\xcc\x01\x02" + struct.pack("<I", 4) + b"abcd" + encode(PORT_VIDEO, b"ok"))
        self.assertEqual([p.payload for p in pkts], [b"ok"])
        self.assertGreater(d.stats.skipped_bytes, 0)

    def test_oversize_length_rejected_and_resynced(self):
        d = Demuxer(max_payload=4096)
        pkts = d.feed(G2_VIDEO_HDR + struct.pack("<I", 4097) + encode(PORT_VIDEO, b"after"))
        self.assertEqual([p.payload for p in pkts], [b"after"])
        self.assertEqual(d.stats.oversize_headers, 1)

    def test_wide_length_counted(self):
        d = Demuxer()
        payload = bytes(0x10000)
        pkts = d.feed(encode(PORT_VIDEO, payload))
        self.assertEqual(len(pkts[0].payload), 0x10000)
        self.assertEqual(d.stats.wide_length_headers, 1)

    def test_incomplete_at_eof(self):
        d = Demuxer()
        blob = encode(PORT_VIDEO, SLICE_LIKE)
        self.assertEqual(d.feed(blob[:-10]), [])
        self.assertEqual(d.finish(), len(blob) - 10)
        self.assertEqual(d.pending, 0)

    def test_pending_never_exceeds_one_bounded_packet(self):
        d = Demuxer(max_payload=1024, max_buffer=2048)
        for chunk in (G2_VIDEO_HDR + struct.pack("<I", 1024), b"\x00" * 500, b"\x55" * 3000,
                      b"\x00" * 700, b"\x55\xcc" * 900):
            d.feed(chunk)
            self.assertLessEqual(d.pending, 8 + 1024)

    def test_invalid_bounds(self):
        with self.assertRaises(ValueError):
            Demuxer(max_payload=0)

    def test_stats_by_port(self):
        d = Demuxer()
        d.feed(encode(PORT_VIDEO, b"a") + encode(PORT_VIDEO, b"b") + encode(PORT_APP_DUML, b"c"))
        self.assertEqual(d.stats.by_port, {PORT_VIDEO: 2, PORT_APP_DUML: 1})


@unittest.skipUnless(os.environ.get("THIRD_EYE_TRACES"), "set THIRD_EYE_TRACES to .upstream/third-eye/traces")
class UpstreamTraceScanTests(unittest.TestCase):
    """Optional: header statistics over third-eye's MIT-licensed G3 bus captures.

    These are low-level USB sniffer records, so LogicLink headers are scanned
    in place (not reassembled). This checks header shape only, not payload.
    """

    def test_header_shape_in_g3_traces(self):
        root = os.environ["THIRD_EYE_TRACES"]
        with open(os.path.join(root, "excerpt.pcapng"), "rb") as fh:
            data = fh.read()
        seen = 0
        i = data.find(b"\x55\xcc")
        while i != -1 and i + 8 <= len(data):
            port = struct.unpack_from("<H", data, i + 2)[0]
            if port in (PORT_VIDEO, PORT_APP_DUML, PORT_GOGGLES_DUML):
                seen += 1
                self.assertEqual(data[i + 6:i + 8], b"\x00\x00")
                self.assertLessEqual(struct.unpack_from("<I", data, i + 4)[0], 65535)
            i = data.find(b"\x55\xcc", i + 1)
        self.assertGreater(seen, 0)


if __name__ == "__main__":
    unittest.main()
