# SPDX-License-Identifier: GPL-2.0-or-later
import struct
import unittest

from fpv_probe.descriptors import (DescriptorError, MAX_CONFIG_TOTAL_LENGTH, parse_configuration)

from synthetic import BULK, configuration, g2_pc_mode_config


class ParseConfigurationTests(unittest.TestCase):
    def test_parses_synthetic_g2_layout(self):
        cfg = parse_configuration(g2_pc_mode_config())
        self.assertEqual(len(cfg.interfaces), 8)
        mi04 = cfg.interfaces[4]
        self.assertEqual(mi04.class_triple, "ff/43/01")
        self.assertEqual([(e.address, e.direction, e.transfer_type, e.max_packet_size)
                          for e in mi04.endpoints],
                         [(0x04, "out", "bulk", 512), (0x85, "in", "bulk", 512)])
        self.assertEqual(cfg.interfaces[2].to_json()["class_hint"], "mass storage (SCSI, bulk-only)")

    def test_skips_class_specific_descriptors(self):
        extra = bytes([5, 0x24, 0x00, 0x10, 0x01])  # CDC header functional descriptor
        raw = bytearray(configuration([(0, 0, (0xFF, 0, 0), [])]))
        raw += extra
        struct.pack_into("<H", raw, 2, len(raw))
        self.assertEqual(len(parse_configuration(bytes(raw)).interfaces), 1)

    def test_rejects_short_input(self):
        with self.assertRaises(DescriptorError):
            parse_configuration(b"\x09\x02\x09")

    def test_rejects_wrong_header(self):
        raw = bytearray(g2_pc_mode_config())
        raw[1] = 0x04
        with self.assertRaises(DescriptorError):
            parse_configuration(bytes(raw))

    def test_rejects_total_length_mismatch(self):
        with self.assertRaises(DescriptorError):
            parse_configuration(g2_pc_mode_config()[:-1])

    def test_rejects_oversize_total_length(self):
        raw = bytearray(9)
        raw[0:2] = b"\x09\x02"
        struct.pack_into("<H", raw, 2, MAX_CONFIG_TOTAL_LENGTH + 1)
        with self.assertRaises(DescriptorError):
            parse_configuration(bytes(raw))

    def test_rejects_zero_length_descriptor(self):
        raw = bytearray(configuration([(0, 0, (0xFF, 0, 0), [])]))
        raw += b"\x00\x05"
        struct.pack_into("<H", raw, 2, len(raw))
        with self.assertRaisesRegex(DescriptorError, "invalid descriptor length"):
            parse_configuration(bytes(raw))

    def test_rejects_descriptor_running_past_end(self):
        raw = bytearray(configuration([(0, 0, (0xFF, 0, 0), [])]))
        raw += b"\x10\x24\x00"
        struct.pack_into("<H", raw, 2, len(raw))
        with self.assertRaises(DescriptorError):
            parse_configuration(bytes(raw))

    def test_rejects_endpoint_before_interface(self):
        raw = bytearray(configuration([], declared_interfaces=0))
        raw += struct.pack("<BBBBHB", 7, 0x05, 0x81, BULK, 512, 0)
        struct.pack_into("<H", raw, 2, len(raw))
        with self.assertRaisesRegex(DescriptorError, "before any interface"):
            parse_configuration(bytes(raw))

    def test_rejects_endpoint_zero(self):
        with self.assertRaises(DescriptorError):
            parse_configuration(configuration([(0, 0, (0xFF, 0, 0), [(0x00, BULK, 64, 0)])]))

    def test_rejects_invalid_packet_size(self):
        with self.assertRaises(DescriptorError):
            parse_configuration(configuration([(0, 0, (0xFF, 0, 0), [(0x81, BULK, 0x7FF, 0)])]))

    def test_rejects_interface_count_mismatch(self):
        with self.assertRaisesRegex(DescriptorError, "bNumInterfaces"):
            parse_configuration(configuration([(0, 0, (0xFF, 0, 0), [])], declared_interfaces=3))

    def test_alternate_settings_count_once(self):
        cfg = parse_configuration(configuration([
            (1, 0, (0xFF, 0xF0, 0x01), []),
            (1, 1, (0xFF, 0xF0, 0x01), [(0x82, BULK, 512, 0), (0x02, BULK, 512, 0)]),
        ]))
        self.assertEqual(cfg.to_json()["interface_count"], 1)
        self.assertEqual(len(cfg.interfaces), 2)

    def test_rejects_non_bytes(self):
        with self.assertRaises(DescriptorError):
            parse_configuration("0902")  # type: ignore[arg-type]


if __name__ == "__main__":
    unittest.main()
