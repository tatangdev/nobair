# SPDX-License-Identifier: GPL-2.0-or-later
import unittest

from fpv_probe import duml

# Reference vectors: CRC-valid frames captured from a stock Goggles 2 (fw 01.11)
# over PC-mode MI04, published as evidence by goggles-bridge
# (docs/research/evidence/pc-control-session.json @ f15306426c0b). Used here only
# as protocol test data; no upstream code is copied.
G2_HEARTBEAT_REQ = "551304032a1c0000400000000020000000b5b2"
G2_HEARTBEAT_RSP = "5514046d1c2a0000c0000000000020000000e26f"
G2_IDENTITY_REQ = "550e04662a3c01004000ff002b4b"
G2_IDENTITY_RSP = ("552f04633c2a0100c000ff00453354205a563930302041432044656320323420323032347c31"
                   "323a33343a3034ca04")
G2_SIM_REQ = "551104922a1c0200400b1a010100009c1f"  # decode-only; never sent by our tools
# Unsolicited 09/43 status push seen on G2 PC-mode MI04 IN (o3-usb-decoder protocol_notes.md:104).
G2_STATUS_PUSH = "550e04660e2a3a01000943034ccc"


class CrcTests(unittest.TestCase):
    def test_vectors_roundtrip_byte_exact(self):
        for h in (G2_HEARTBEAT_REQ, G2_HEARTBEAT_RSP, G2_IDENTITY_REQ, G2_IDENTITY_RSP,
                  G2_SIM_REQ, G2_STATUS_PUSH):
            raw = bytes.fromhex(h)
            self.assertEqual(duml.encode(duml.decode(raw)), raw, h)

    def test_header_crc8(self):
        raw = bytes.fromhex(G2_HEARTBEAT_REQ)
        self.assertEqual(duml.crc8(raw[:3]), raw[3])


class DecodeTests(unittest.TestCase):
    def test_heartbeat_fields(self):
        f = duml.decode(bytes.fromhex(G2_HEARTBEAT_REQ))
        self.assertEqual((duml.fmt_addr(f.src), duml.fmt_addr(f.dst)), ("10/1", "28/0"))
        self.assertEqual((f.cmd, f.seq, f.ack_type, f.response), ("00/00", 0, 2, False))
        self.assertEqual(f.payload.hex(), "000020000000")

    def test_identity_reply_text(self):
        f = duml.decode(bytes.fromhex(G2_IDENTITY_RSP))
        self.assertTrue(f.response)
        self.assertEqual(duml.reply_status(f), 0)
        self.assertTrue(f.payload[1:].startswith(b"E3T ZV900 AC"))

    def test_is_reply_to(self):
        req = duml.decode(bytes.fromhex(G2_IDENTITY_REQ))
        rsp = duml.decode(bytes.fromhex(G2_IDENTITY_RSP))
        self.assertTrue(duml.is_reply_to(rsp, req))
        self.assertFalse(duml.is_reply_to(rsp, duml.decode(bytes.fromhex(G2_HEARTBEAT_REQ))))

    def test_rejects_bad_crc16(self):
        raw = bytearray.fromhex(G2_HEARTBEAT_REQ)
        raw[-1] ^= 1
        with self.assertRaisesRegex(duml.DumlError, "CRC16"):
            duml.decode(bytes(raw))

    def test_rejects_bad_crc8(self):
        raw = bytearray.fromhex(G2_HEARTBEAT_REQ)
        raw[3] ^= 1
        with self.assertRaisesRegex(duml.DumlError, "CRC8"):
            duml.decode(bytes(raw))

    def test_rejects_length_mismatch_and_short(self):
        with self.assertRaises(duml.DumlError):
            duml.decode(bytes.fromhex(G2_HEARTBEAT_REQ)[:-1])
        with self.assertRaises(duml.DumlError):
            duml.decode(b"\x55\x00")

    def test_encode_bounds(self):
        with self.assertRaises(duml.DumlError):
            duml.encode(duml.Frame(0, 0, 0, 0, 0, bytes(1100)))
        with self.assertRaises(duml.DumlError):
            duml.encode(duml.Frame(0, 0, 0x10000, 0, 0))
        with self.assertRaises(duml.DumlError):
            duml.addr(32, 0)


class SplitterTests(unittest.TestCase):
    def stream(self):
        return b"".join(bytes.fromhex(h) for h in
                        (G2_HEARTBEAT_RSP, G2_STATUS_PUSH, G2_IDENTITY_RSP))

    def test_coalesced(self):
        frames = duml.StreamSplitter().feed(self.stream())
        self.assertEqual([f.cmd for f in frames], ["00/00", "09/43", "00/ff"])

    def test_split_at_every_offset(self):
        blob = self.stream()
        for cut in range(1, len(blob)):
            s = duml.StreamSplitter()
            frames = s.feed(blob[:cut]) + s.feed(blob[cut:])
            self.assertEqual(len(frames), 3, cut)
            self.assertEqual(s.skipped_bytes, 0)

    def test_garbage_and_corruption_resync(self):
        bad = bytearray.fromhex(G2_STATUS_PUSH)
        bad[-2] ^= 0xFF
        s = duml.StreamSplitter()
        frames = s.feed(b"\x00\x55\x01" + bytes(bad) + bytes.fromhex(G2_IDENTITY_RSP))
        self.assertEqual([f.cmd for f in frames], ["00/ff"])
        self.assertGreater(s.skipped_bytes, 0)
        self.assertGreaterEqual(s.crc_errors, 1)

    def test_buffer_bound(self):
        s = duml.StreamSplitter(max_buffer=1024)
        s.feed(bytes.fromhex(G2_HEARTBEAT_RSP)[:4] + b"\x00" * 2000)
        self.assertLessEqual(s.pending, 1024)


if __name__ == "__main__":
    unittest.main()
