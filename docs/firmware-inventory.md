# Realtek firmware inventory

Checked 2026-12-08 against the pinned revisions Nobair builds:
- Kepyur `bd401c4e`
- wifi-sdr `7619defc`
- devourer `80f0284f` (snokvist fork; OpenIPC master has identical copies of all these files)
- linux-firmware `a77c4f61`

Raw blobs were extracted from the C arrays for hashing only. Nothing in the submodules was changed.

> These are technical findings, not legal conclusions. The questions at the end need a qualified reviewer before any public binary that includes the analog receiver.

## What the full build compiles in

wifi-sdr's `CMakeLists.txt` forces devourer's chip options with `set(DEVOURER_<chip> … FORCE)`: 8822B, 8822C and 8822E on, every other chip off. The build therefore compiles these devourer files, as `ninja -t deps` shows:
- `hal/hal8822{b,c,e}_fw.c`
- `hal/phydm/…/Hal8822{b,c,e}_PhyTables.c`
- `Hal8822c_IqkNctl.c`

The DJI-only build (`NOBAIR_SDR = 0`) contains none of them.

| Chip | Path in devourer | Array | Size (bytes) | SHA-256 of the raw blob | Firmware version | Stated origin (file header) | Identical file with explicit redistribution terms? | Needed for our hardware? |
|---|---|---|---|---|---|---|---|---|
| RTL8822B (Jaguar2) | `hal/hal8822b_fw.c` | `array_mp_8822b_fw_nic` | 161240 | `a72da690597bfa99d8eb6fc2ab090d18d8ad92ac2befd35db1c9e3662d8d8418` | 30.20.0 (built 2020-05-14) | "Extracted (NIC image only) from OpenHD/rtl88x2bu (Realtek FW)" | **Yes.** Byte-identical to linux-firmware `rtw88/rtw8822b_fw.bin` (same SHA-256, verified). | **Yes.** The Archer T4U v3, T3U and T3U Plus are all RTL8812BU (`wifi-sdr src/session.h`), and Kepyur always opens that chip (`native/radio/radio.cpp`). |
| RTL8822C (Jaguar3) | `hal/hal8822c_fw.c` | `array_mp_8822c_fw_nic` | 200624 | `87291ebb20f46c75b16bbab85572eb1d7487dc550814f5f4cba4e9f465a85b51` | 9.17.0 | "libc0607/rtl88x2cu-20230728" | **No.** linux-firmware `rtw88/rtw8822c_fw.bin` is a different version (9.9.15, SHA-256 `3deecb31…`). | No at runtime. It is linked only because wifi-sdr's `cpu8822c.cpp` references the array. |
| RTL8822E (Jaguar3) | `hal/hal8822e_fw.c` | `array_mp_8822e_fw_nic` | 199928 | `c7bcb430be433488ff21e4a84484fbb294a04ce96db1053a01a2168ef10e5c13` | 1.30.0 (built 2025-07-20) | "OpenHD/rtl88x2eu" | **No.** linux-firmware has no 8822E entry. | No. |

**PHY tables** are register/value tables, not firmware programs:
- `Hal8822b_PhyTables.c`
- `Hal8822c_PhyTables.c`
- `Hal8822e_PhyTables.c`
- `Hal8822c_IqkNctl.c`, which contains calibration register writes.

Their headers in devourer say only "Auto-generated … Source: …", and `IqkNctl.c` has no header. They have not been byte-checked against upstream. Only the 8822B table is needed for our hardware.

## Upstream copyright and licence statements (quoted or summarised from the files)

- **Driver trees the arrays came from:**
  - The upstream `hal8822*_fw.c` files in OpenHD/rtl88x2bu, libc0607/rtl88x2cu-20230728 and OpenHD/rtl88x2eu, and the matching PHY table sources, all carry: "Copyright(c) 2007 - 2017 Realtek Corporation. This program is free software; you can redistribute it and/or modify it under the terms of version 2 of the GNU General Public License…"
  - The repo licences are GPL-2.0, except **libc0607/rtl88x2cu-20230728, whose LICENSE file is GPL-3.0** even though its files say "version 2". The 8822C blob and the 8822C PHY tables come from that repo.
- **devourer's copies** of those files carry no licence or copyright header, only the provenance comment. devourer's README says "GPL-2.0" and says nothing specific about the Realtek firmware.
- **linux-firmware** (`WHENCE`, rtw88 entry):
  - "Sent to Larry Finger by Realtek engineer Yan-Hsuan Chuang… File: rtw88/rtw8822b_fw.bin… Licence: Redistributable. See LICENCE.rtlwifi_firmware.txt for details."
  - That licence (Copyright (c) 2010, Realtek) allows "Redistribution and use in binary form, **without modification**". Its conditions:
    - keep the copyright notice and disclaimer in the documentation;
    - no endorsement using Realtek's name;
    - "No reverse engineering, decompilation, or disassembly of this software is permitted".
  - It also gives a limited patent grant "alone, or in combination with an operating system licensed under an approved Open Source license".
- **Comparable project:** derv82/wifit3 (`docs/FIRMWARE.md`, GPL-2.0-only) lists the same 8822B v30.20 and 8822C v9.17 images. It ships them as **separate `.bin` files**, each with the verbatim linux-firmware licence, a WHENCE-style table and SHA-256 checks, not compiled into the program. It states its position that these blobs follow Realtek's firmware terms, not the GPL. That is that project's view, not an authority, but its notice format is a useful model.

## Can unnecessary firmware be left out?

**Yes, technically, without changing upstream files.** This was tried in a scratch build, not in the repo, and not on hardware:
- Setting normal CMake variables `DEVOURER_JAGUAR3_8822C=OFF` and `DEVOURER_JAGUAR3_8822E=OFF` before `add_subdirectory` gets past wifi-sdr's `FORCE` (CMake policies CMP0126 and CMP0077). After that, only `hal8822b_fw.c` and `Hal8822b_PhyTables.c` are compiled.
- The link then misses exactly two symbols, `array_mp_8822c_fw_nic` and `array_mp_8822c_fw_nic_len`, referenced from wifi-sdr's `cpu8822c.cpp`.
- A small Nobair-owned stub (an empty array with length 0) satisfies the link. The probe tool then builds and runs (it reports "adapter not found" without an adapter).
- If an 8822C adapter were ever selected, wifi-sdr would fail with "firmware array missing/invalid" instead of misbehaving.

This would remove the 8822C/E firmware and tables, including the material traced to a GPL-3.0-licensed repo, from the full build. **Not applied yet.** It changes the analog receiver binary, so do it together with the first adapter test.

## Loading firmware at runtime instead of embedding it

- **devourer can't do it today for Realtek chips.** `RtlJaguar2Device` always calls `download_default_firmware()` with the embedded array. A `HalmacJaguar2Fw::download_firmware(const uint8_t*, size_t)` method exists, but nothing reaches it from configuration.
- Runtime loading would need a devourer change (or a patch kept outside it, which isn't possible here without modifying upstream files). wifi-sdr's `vendor_prologue()` also reads the embedded array directly.
- **The format would not be a problem for 8822B:** the embedded blob is the linux-firmware file, byte for byte. devourer already loads MT7612U firmware from disk at runtime, which shows the pattern.
- **Licence effect, not concluded:** a separate unmodified `.bin` with its own licence file looks more like what linux-firmware and wifit3 do, but it doesn't settle by itself whether the combined program, which also uploads wifi-sdr's own code next to part of that firmware, raises other questions.

## Questions for legal review

1. Which terms govern the 8822B blob as Nobair would ship it?
   - the linux-firmware Realtek licence, since the bytes are identical, or
   - the "version 2 of the GNU GPL" header of the driver source file it was extracted from?

   Can a GPL-2.0-only binary contain it as a compiled-in constant, or should it ship as a separate file?
2. wifi-sdr uploads its own MIPS code to the chip together with the first 0x230 bytes of the vendor 8822B firmware, after loading the full vendor image. Does that relate to the "without modification" or "no reverse engineering" conditions? Do those bind redistributors, or only people who modify or analyse the firmware?
3. Current builds still contain the 8822C material from a GPL-3.0-licensed repo and the 8822E material with no linux-firmware counterpart. What notice would they need, and is that a reason to apply the exclusion above before any release?
4. What attribution do the PHY tables need, given they are GPL-v2-headed Realtek driver data whose copies carry no header?
