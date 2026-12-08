# SPDX-License-Identifier: GPL-2.0-or-later
"""fpv_probe: read-only USB descriptor discovery for DJI Goggles 2 research.

This package never writes to a USB device. It does not open devices, set
configurations, claim interfaces, detach kernel drivers, reset, or send
control/bulk transfers. See research/dji/README.md.
"""

__version__ = "0.1.0"
