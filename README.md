# FPV Spectator (provisional)

Offline, native Apple Silicon macOS spectator viewer for group FPV flying.

> **Status 2026-12-07: direct Goggles 2 USB research is PARKED** (user decision after B5c). Evidence level L2: registration accepted and app heartbeats kept alive over PC-mode MI04; version step rejected (`e3`); no video on any interface. Tooling, tests, logs and local raw captures are preserved. Revisit only on a new public source for a PC-mode video path, a goggles firmware change, or a G2 live-view sharing service.

**Phase 1 (direct USB research):** Can stock DJI Goggles 2 send live aircraft video directly to a Mac over USB? Not achieved (control path to L2 only). See:

- `CLAUDE.md` — project rules and scope
- `docs/research/dji-goggles-2.md` — research brief
- `docs/research/source-index.md` — pinned upstream sources and what they actually show
- `docs/research/experiment-log.md` — hypotheses, prior negatives, run log
- `docs/research/phase1-report.md` — **Phase 1 report: results and recommendations**
- `docs/research/phase1b-analysis.md` — Phase 1B session-failure analysis
- `docs/prompts/CLAUDE-KICKOFF-PROMPT.md` — original project kickoff prompt
- `research/dji/` — `fpv_probe`, a read-only descriptor discovery tool

## First passive hardware session

Everything below is read-only. You handle the physical side: bench only, **props off**, air-unit cooling, don't arm. Use only one cable setup at a time.

Before starting, write down: goggles firmware (goggles menu), air unit model and firmware, whether live view from the aircraft shows in the goggles, and each cable/adapter used (brand and type, USB-C↔C or USB-A↔C).

Before any hardware session, check that no other software is talking to the goggles. On 2026-12-07, DJI Assistant 2's background `DJIService` grabbed exclusive ownership of the goggles and opened MI03/MI04:

```sh
pgrep -fl 'DJIService|DJI Assistant' || echo "no DJI Assistant processes"
```

Quit DJI Assistant 2 from its menu if it is running. Don't kill its processes blindly; ask if it won't quit.

Prerequisite for step 3: the PyUSB venv in `research/dji/README.md`. **Ask Claude/approve before installing.** Steps 1–2 need nothing extra.

### 1. Baseline — goggles disconnected

```sh
cd "$(git rev-parse --show-toplevel)"
S="captures/$(date +%Y%m%d-%H%M%S)"; mkdir -p "$S"
{ sw_vers; uname -m; csrutil status; } > "$S/host.txt"
system_profiler SPUSBHostDataType -json > "$S/0-baseline-usb.json"
ioreg -p IOUSB -l -w 0                 > "$S/0-baseline-ioreg-usb.txt"
ioreg -l -w 0                          > "$S/0-baseline-ioreg-full.txt"
ifconfig -a                            > "$S/0-baseline-ifconfig.txt"
echo "$S"
```

Note: the brief's `SPUSBDataType` does not exist on this macOS (27.2.1). `SPUSBHostDataType` is the current name.

### 2. Connected — repeat once per cable setup

Power the goggles, wait for them to boot to the normal view with the aircraft link up, then connect. Use the same `S` as above (re-set it if you opened a new shell). Set `C` to the setup you are using:

- **A:** USB-C↔C data cable, Mac port directly → `C=a-usbc-usbc`
- **B:** USB-A↔C data cable through the Mac's USB-C-to-A adapter → `C=b-usba-adapter`

```sh
C=a-usbc-usbc      # or: C=b-usba-adapter
sleep 5
system_profiler SPUSBHostDataType -json > "$S/1-$C-usb.json"
ioreg -p IOUSB -l -w 0                 > "$S/1-$C-ioreg-usb.txt"
ioreg -l -w 0                          > "$S/1-$C-ioreg-full.txt"
ifconfig -a                            > "$S/1-$C-ifconfig.txt"
/usr/bin/log show --last 2m --style compact --predicate 'subsystem CONTAINS "usb" OR process == "kernel"' > "$S/1-$C-log.txt" 2>&1
diff "$S/0-baseline-ioreg-usb.txt" "$S/1-$C-ioreg-usb.txt" | grep -E 'idVendor|idProduct|USB Product Name|Device Speed|^[<>] *\+-o' | head -40
```

Expected from upstream, not yet observed here: with setup A, the goggles may take the host role and **nothing enumerates**. That is a result, not a failure, so record it and do not retry with other tricks. With setup B, upstream saw `2ca3:0020` at high speed with 8 interfaces.

Unplug, wait 10 s, and only then try the other setup.

### 3. Descriptor dump (after PyUSB install is approved)

While setup B (or whichever setup enumerated) is connected:

```sh
research/dji/.venv/bin/python -m fpv_probe discover --libusb /opt/homebrew/lib/libusb-1.0.dylib \
  > "$S/2-$C-fpv_probe.json"; echo "exit=$?"
```

This only reads cached descriptors. No claim, no configuration change, no writes.

### 4. Before sharing

The `captures/` directory is gitignored. Raw `ioreg`/`system_profiler` output contains serial numbers. Redact before pasting anywhere:

```sh
sed -E -e 's/("(USB Serial Number|kUSBSerialNumberString|Serial Number|serial_num)"[[:space:]]*[=:][[:space:]]*)"[^"]*"/\1"<redacted>"/g' FILE
```

Then share `$S/2-*-fpv_probe.json` and the `diff` lines with Claude. Stop and report if anything unexpected happens: disconnects, heat, the goggles leaving live view, or new popups.

### What needs separate approval later
Installing PyUSB; claiming any interface; sending the documented MI04 heartbeat/identity requests (H1); any listen on vendor endpoints (H2a); anything else. See `docs/research/experiment-log.md`.
