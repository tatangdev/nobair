# SPDX-License-Identifier: GPL-2.0-or-later
"""Byte-exact regression fixtures from our own Goggles 2 runs (OBS-LOCAL, 2026-12-07).

Frames below were transmitted to / received from our G2 (fw 01.13, O4 Pro) during
stage B (captures/20261207-110611/8-H2bB-result.json) and B3b (14-H2bB3b-result.json).
They pin serialization so later code cannot silently change what was tested.
"""
import struct
import unittest

from fpv_probe import duml, registration as rg

OUR_REGISTER = "551b04752a3c010040008817000023004150500000000000026a22"
OUR_VERSION_G2 = "551c041b2a3c02004000881d000100000000010600312e31352eaad8"
OUR_VERSION_G3 = "551d04df2a3c02004000881d000100000000010700312e32312e315ae5"
REPLY_REGISTER_ACCEPTED = "551104923c2a0100c00088180000002738"
REPLY_VERSION_E3 = "550e04663c2a0200c00088e3aca9"

# Upstream capture payloads (bytes only): o3-usb-decoder gold_app_seq.py:41-42 (G2),
# third-eye pryer/app.py:121-142 docstring (G3).
CAPTURE_G2_REGISTER = "1700002300415050000000000002"
CAPTURE_G2_VERSION = "1d000100000000010600312e31352e"
CAPTURE_G3_VERSION = "1d000100000000010700312e32312e31"


def version_fields(p):
    op, f1, f2, f3, ln = struct.unpack_from("<BBIHH", p)
    return op, f1, f2, f3, ln, p[10:]


class TransmittedFramesTests(unittest.TestCase):
    def test_tool_still_emits_exactly_what_was_sent(self):
        _, reg, ver = rg.Plan().own_requests()
        self.assertEqual(duml.encode(reg).hex(), OUR_REGISTER)
        self.assertEqual(duml.encode(ver).hex(), OUR_VERSION_G2)
        _, _, ver3 = rg.Plan(version_variant="third-eye-g3").own_requests()
        self.assertEqual(duml.encode(ver3).hex(), OUR_VERSION_G3)

    def test_sent_payloads_equal_upstream_capture_payloads(self):
        self.assertEqual(duml.decode(bytes.fromhex(OUR_REGISTER)).payload.hex(), CAPTURE_G2_REGISTER)
        self.assertEqual(duml.decode(bytes.fromhex(OUR_VERSION_G2)).payload.hex(), CAPTURE_G2_VERSION)
        self.assertEqual(duml.decode(bytes.fromhex(OUR_VERSION_G3)).payload.hex(), CAPTURE_G3_VERSION)

    def test_version_length_counts_unsent_nul(self):
        for h in (CAPTURE_G2_VERSION, CAPTURE_G3_VERSION):
            op, f1, f2, f3, ln, s = version_fields(bytes.fromhex(h))
            self.assertEqual((op, f1, f2, f3), (0x1D, 0, 1, 0x0100))
            self.assertEqual(ln, len(s) + 1)
            self.assertNotIn(b"\x00", s)

    def test_routing_ack_and_seq(self):
        for h, seq in ((OUR_REGISTER, 1), (OUR_VERSION_G2, 2), (OUR_VERSION_G3, 2)):
            f = duml.decode(bytes.fromhex(h))
            self.assertEqual((duml.fmt_addr(f.src), duml.fmt_addr(f.dst), f.cmd, f.ack_type, f.seq, f.response),
                             ("10/1", "28/1", "00/88", 2, seq, False))


class RepliesTests(unittest.TestCase):
    def test_e3_is_a_matched_single_byte_result_code(self):
        req = duml.decode(bytes.fromhex(OUR_VERSION_G2))
        rsp = duml.decode(bytes.fromhex(REPLY_VERSION_E3))  # CRCs verified by decode()
        self.assertTrue(duml.is_reply_to(rsp, req))
        self.assertEqual(rsp.ack_type, 2)
        self.assertEqual(rsp.payload, b"\xe3")
        # Not an opcode echo: successful 00/88 replies start with the op (or op+1).
        self.assertNotIn(rsp.payload[0], (0x1D, 0x1E))

    def test_register_accept_is_opcode_echo(self):
        req = duml.decode(bytes.fromhex(OUR_REGISTER))
        rsp = duml.decode(bytes.fromhex(REPLY_REGISTER_ACCEPTED))
        self.assertTrue(duml.is_reply_to(rsp, req))
        self.assertEqual(rsp.payload, bytes.fromhex("18000000"))


if __name__ == "__main__":
    unittest.main()
