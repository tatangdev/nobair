# fpv_probe — read-only DJI USB discovery

A small, disposable research tool for Phase 1. It lists DJI (VID `2ca3`) USB devices and their **cached** descriptors as JSON. It compares interface 4 against the upstream-reported Goggles 2 MI04 profile.

`discover`/`inspect` never open the device, read string descriptors, get/set the configuration, claim interfaces, detach kernel drivers, reset, clear halts, or perform transfers. `capture` is a disabled placeholder (exit 4). `handshake` (H1) is a **dry run by default**: it prints the exact two frames and touches no USB. Only `--execute` transmits, and that needs explicit user approval (see below).

Descriptors cannot tell Goggles 2 from Goggles 3 or N3, because all of them report `2ca3:0020`. The output says `model_identified: false` until an approved identity read exists.

## Run tests (no hardware, no installs)

```sh
cd research/dji
PYTHONPATH=.:tests python3 -m unittest discover -s tests -v
# optional: also scan third-eye's G3 traces for LogicLink header shape
THIRD_EYE_TRACES=../../.upstream/third-eye/traces PYTHONPATH=.:tests .venv/bin/python -m unittest discover -s tests
```

The tests use synthetic descriptors (`tests/synthetic.py`, `fixtures/synthetic_g2_pc_mode.json`) and fake PyUSB objects. The fakes fail the test if any forbidden USB call is made. Synthetic output proves nothing about real hardware. With pytest installed in the venv, `python -m pytest` also works.

## Offline usage

```sh
cd research/dji
python3 -m fpv_probe --help
python3 -m fpv_probe discover --fixture fixtures/synthetic_g2_pc_mode.json
python3 -m fpv_probe inspect  --fixture fixtures/synthetic_g2_pc_mode.json --bus 1 --address 5
```

## Live usage (needs PyUSB — install only after approval)

Proposed setup (not yet run). It uses the system Python 3.9 and an isolated venv, and pins the PyUSB version goggles-bridge tested on macOS:

```sh
python3 -m venv research/dji/.venv
research/dji/.venv/bin/python -m pip install 'pyusb==1.3.1'
# optional: research/dji/.venv/bin/python -m pip install 'pytest>=8'
```

libusb is already installed (Homebrew 1.0.30). The tool looks for `/opt/homebrew/lib/libusb-1.0.dylib` and `/usr/local/lib/libusb-1.0.dylib`, then PyUSB's default search, or you can pass `--libusb PATH`.

```sh
cd research/dji
.venv/bin/python -m fpv_probe discover            # all DJI devices
.venv/bin/python -m fpv_probe discover --all      # plus non-DJI VID:PID list (no descriptors)
.venv/bin/python -m fpv_probe inspect --bus B --address A
```

No `sudo` is needed or wanted. On macOS, reading cached descriptors does not need device access.

## Output and exit codes

JSON goes to stdout and diagnostics to stderr. `usb_writes` is 0 for everything except `handshake --execute`.

| Code | Meaning |
|---|---|
| 0 | discover finished (including "no DJI device"); inspect selected exactly one device |
| 1 | backend error: PyUSB/libusb missing, enumeration timeout (`--timeout`, default 10 s), bad fixture |
| 2 | inspect: no matching DJI device |
| 3 | inspect: more than one match. The tool refuses to guess; pass `--bus/--address` |
| 4 | `capture`: intentionally not implemented |
| 5 | `handshake --execute` refused by a precondition (DJI Assistant running, invalid plan) |
| 6 | `handshake --execute` ran but stopped early (no/mismatched/error reply, transport error) |

Output contains bus/address/port path but no serial numbers. Save live output under the ignored `captures/` directory, not in git.

## Not yet verified
- That PyUSB descriptor iteration on macOS 27 + libusb 1.0.30 really triggers no device I/O. This is expected from libusb's darwin backend, which reads cached IOKit descriptors, but has not been observed.
- Any behaviour against a real Goggles 2.

## H1 handshake (approval-gated)

```sh
.venv/bin/python -m fpv_probe handshake                 # dry run: plan + exact bytes, no USB
.venv/bin/python -m fpv_probe handshake --execute \
   --libusb /opt/homebrew/lib/libusb-1.0.dylib --listen 3 \
   --raw-out ../../captures/<session>/h1-rx.bin           # ONLY after approval
```

`--execute`:
- refuses if DJI Assistant 2 / DJIService is running;
- selects exactly one `2ca3:0020` and requires MI04 to match the reference;
- claims interface 4 only;
- sends heartbeat `00/00` → `28/0` and identity `00/ff` → `28/1` from `10/1`, at most 2 Hz, waiting at most 1 s for each reply;
- listens passively for up to 5 s, with a hard cap of 10 s;
- never answers goggles requests and never sends simulator mode;
- releases the interface.

Implicit libusb/PyUSB behaviour is documented in `fpv_probe/mi04.py`: a GET_CONFIGURATION read, and on macOS an endpoint halt clear after each timed-out read. A completed H1 is a control result only.

## H2b stage A: identity reply (approval-gated)

```sh
.venv/bin/python -m fpv_probe identity-reply            # dry run: exact frames, no USB
.venv/bin/python -m fpv_probe identity-reply --execute --libusb /opt/homebrew/lib/libusb-1.0.dylib \
   --listen 4 --raw-out ../../captures/<session>/h2bA-rx.bin   # ONLY after approval
```

Sends the H1 heartbeat, waits for one `00/81` probe matching the H1 observation, and answers it once ("APP" record, third-eye layout, ack 0). It then only observes whether `00/82` or anything new follows. The reply layout is unverified for G2 (`docs/research/logiclink-and-registration.md` §5).

## B5 (version value / timing / camcap): approval-gated

```sh
.venv/bin/python -m fpv_probe register --version-variant dji-fly-1.21.4 --continue-after-version-reject --passive-extra             # B5a dry run
.venv/bin/python -m fpv_probe register --version-variant dji-fly-1.21.4 --back-to-back --continue-after-version-reject --passive-extra  # B5b dry run
.venv/bin/python -m fpv_probe register --version-variant dji-fly-1.21.4 --camcap --continue-after-version-reject --passive-extra     # B5c dry run (pending approval)
```

Add `--execute --libusb /opt/homebrew/lib/libusb-1.0.dylib --bus B --address A --listen 15 --raw-out ../../captures/<session>/<name>.bin` only for an approved run.

## R1: userspace RNDIS (approval-gated)

`fpv_probe/rndis.py` is a pure codec: RNDIS messages, Ethernet/ARP/IPv4/UDP, and the DJI UDP live-view session. `fpv_probe/rndis_usb.py` holds the link and the runners. They are written from Evols/dji-goggles-bridge PROTOCOL.md @ 72c5f1d (CC-BY-4.0, attribution in the module docstring) and the Microsoft RNDIS layouts. No Evols code is copied; the 38-byte handshake parameter block is reproduced as data.

```sh
.venv/bin/python -m fpv_probe rndis --stage a     # dry run: control messages, caps
.venv/bin/python -m fpv_probe rndis --stage b     # dry run: + handshake bytes, ACK policy, stop rules
# approved runs only:
.venv/bin/python -m fpv_probe rndis --stage a --execute --libusb /opt/homebrew/lib/libusb-1.0.dylib --bus B --address A --listen 10
.venv/bin/python -m fpv_probe rndis --stage b --execute --libusb /opt/homebrew/lib/libusb-1.0.dylib --bus B --address A --listen 15 --h264-out ../../captures/<session>/r1b.h264
```

What `--execute` does:
- Claims MI00 + MI01 only and uses class requests `21/00` and `a1/01` on MI00.
- Reads `0x82`/`0x81`, writes `0x01`, then sends HALT and releases.
- Never resets, sets the configuration, sends SET_INTERFACE, detaches drivers or creates an OS network interface.
- Answers only ARP for `192.168.60.1`.
- Caps: R1a 10 s / 40 writes, R1b 25 s / 3600 writes, at most 3 handshakes.

A handshake reply or type-1 state packets are **not** video success.
