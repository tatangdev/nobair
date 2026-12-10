# Acknowledgements

Nobair is mostly integration work. The radio, the decoders and the DJI video extraction it relies on were built by other people. This page says who they are, what each project does for Nobair, and how Nobair uses it.

Licence details, pinned revisions and redistribution notes are in [docs/third-party-licenses.md](docs/third-party-licenses.md).

## Core technologies

### Kepyur

- **What it is:** an analog and HDZero FPV video receiver that uses a cheap USB Wi-Fi adapter (RTL8812BU) as a software-defined radio.
- **Credit:** Gilang ([gilankpam](https://github.com/gilankpam)) and contributors. https://github.com/gilankpam/kepyur
- **What it does for Nobair:** the whole analog receiver (Nobair builds it without its HDZero part):
  - opening and running the adapter, scanning the bands, tuning;
  - analog NTSC/PAL decoding;
  - diversity, the colour filter, and the status and link readout.

  Nobair's channel list, manual tuning and readout follow Kepyur's design.
- **How Nobair uses it:**
  - An **unmodified** git submodule (`third_party/kepyur`).
  - Built for macOS by Nobair's own CMake wrapper in `native/sdr/`. Two small compatibility pieces replace Linux-only code from outside Kepyur's tree: CPU affinity and `gettid`.
  - A C bridge (`fpv_sdr_*`) turns Kepyur's finished pictures into GPU buffers for the app.
  - Compiled into the app as static libraries.
- Nobair did not write any of Kepyur's receiver or signal-processing code.

### wifi-sdr

- **What it is:** turns RTL8812BU/8822B Wi-Fi adapters into raw-IQ software-defined radios.
- **Credit:** snokvist and contributors. https://github.com/snokvist/wifi-sdr
- **How Nobair uses it:**
  - Kepyur's own submodule. Kepyur pins a fork at https://github.com/gilankpam/wifi-sdr (branch `kepyur-base`).
  - Compiled unmodified, as part of Kepyur.
  - Its small programs for the adapter's on-chip processor are assembled at build time.

### devourer

- **What it is:** a userspace driver for Realtek USB Wi-Fi chipsets, built on libusb.
- **Credit:** the OpenIPC contributors (https://github.com/OpenIPC/devourer), including Realtek's original driver code that it contains.
- **How Nobair uses it:**
  - wifi-sdr's submodule. wifi-sdr pins snokvist's fork, https://github.com/snokvist/devourer (branch `pr/band-change-antenna`).
  - Compiled unmodified.
  - It includes **Realtek** firmware and register tables for the RTL8822B/C/E chips, taken from Realtek's Linux drivers (Copyright Realtek Corporation). The 8822B firmware is identical to the one Realtek publishes through linux-firmware. See [docs/firmware-inventory.md](docs/firmware-inventory.md).

### Cosmostreamer

- **What it is:** software for a Raspberry Pi that takes the video from DJI goggles over USB and streams it over the network.
- **Credit:** the Cosmostreamer developers. https://cosmostreamer.com/
- **How Nobair uses it:**
  - An **external integration** only. Nobair receives the raw H.264 stream that Cosmostreamer sends over UDP.
  - Nobair contains no Cosmostreamer code and does not distribute it.
  - Cosmostreamer is a separate product with its own terms, set up by the user on their own Raspberry Pi.

### FFmpeg

- **What it is:** the widely used multimedia library.
- **Credit:** the FFmpeg developers. https://ffmpeg.org/
- **How Nobair uses it:**
  - Nobair uses only libavcodec's H.264 parser and decoder, with Apple VideoToolbox hardware decoding, plus libavutil.
  - All of it is behind one small C file (`rust/native/fpv_decoder.c`).
  - Development builds link Homebrew's FFmpeg. A redistributable build will bundle a minimal LGPL build ([docs/architecture/packaging.md](docs/architecture/packaging.md)).

## Libraries and frameworks

- **libusb:** USB access for the analog receiver. https://libusb.info/ (LGPL-2.1-or-later). Development builds link Homebrew's copy.
- **Flutter** and **Dart**: the app framework and language. https://flutter.dev/ (BSD-3-Clause). Flutter bundles its own licence notices for the engine and Dart packages. The **Material Icons** font (Google) ships with its own licence file in the Flutter SDK; it is not in Flutter's notices file.
- **Riverpod** (`flutter_riverpod`, `riverpod`): app state. https://riverpod.dev/ (MIT), by Remi Rousselet and contributors.
- **shared_preferences**: saved settings. Part of the Flutter packages (BSD-3-Clause).
- **Apple frameworks**: VideoToolbox, CoreVideo, Metal (through Flutter) and the macOS SDK.

The full list of Dart packages, including transitive ones, is in `apps/spectator/pubspec.lock`. The Rust core has no third-party crates.

## Inspiration

- **Mornye** (https://github.com/mornyeapp/Mornye) showed that Flutter and Rust work well together for a cross-platform desktop app. Nobair follows its general approach: a C ABI over `dart:ffi`, and its commit conventions. **No Mornye code is used.** Mornye is LGPL-3.0, which couldn't be combined with Nobair's GPL-2.0-only parts anyway.
- The reference `ffplay` command, from the FFmpeg project, was the first working way to watch the Cosmostreamer stream. Nobair's playback was measured against it.

## Development tools

These are not part of the app:
- Claude Code, which was used to develop Nobair (see the README).
- CMake, Ninja, pkgconf and GNU binutils for MIPS, used to build the analog receiver.
- Xcode, CocoaPods and the Rust toolchain.

If you are an author of one of these projects and something here is wrong or missing, please open an issue. We will fix it.
