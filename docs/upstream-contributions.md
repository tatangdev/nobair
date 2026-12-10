# Possible upstream contributions

Nobair uses Kepyur, wifi-sdr and devourer **unmodified** (pinned submodules, see [ACKNOWLEDGMENTS.md](../ACKNOWLEDGMENTS.md)). Everything Nobair needs to build them on macOS lives outside the submodules, in `native/sdr/`.

This page lists small changes that might also help other users of those projects. **Nothing here has been proposed upstream.** Opening issues or pull requests needs the project owner's approval first. Each item should also be checked against the current upstream code at that time, because these projects move quickly.

## Kepyur (github.com/gilankpam/kepyur, pinned `bd401c4`)

### 1. macOS build of the radio (CPU affinity)

- **Today:** Kepyur's `native/radio/cores.cpp` uses Linux CPU-affinity and cpufreq APIs. Nobair replaces that file with `native/sdr/compat/cores_macos.cpp`, which follows the same contract as Kepyur's existing `__EMSCRIPTEN__` branch: there is no fastest core and nothing gets pinned.
- **Upstream option:** add an `__APPLE__` branch next to the `__EMSCRIPTEN__` one in `cores.cpp`. That would let Kepyur's own `radio_unit` test build on macOS too.
- **Specific to Nobair?** No. It applies to any macOS build of Kepyur.

### 2. `gettid()` and thread priority on macOS

- **Today:** macOS has no `gettid()`. Nobair force-includes `native/sdr/compat/kp_macos_compat.h`, which returns -1. On macOS, `setpriority(PRIO_PROCESS, id, ...)` takes a **process** id, so passing a real thread id could renice an unrelated process. With -1 the call fails harmlessly, and Kepyur logs it and keeps the default priority.
- **Upstream option:** skip the per-thread renice on Apple platforms. Alternatively, use a macOS QoS class (`pthread_set_qos_class_self_np`) for the DSP threads. That would also restore the priority boost on macOS, which the shim gives up. Measure it before proposing it.
- **Specific to Nobair?** No.

### 3. Analog picture shimmers up and down by one line

- **Today:** Kepyur shows each interlaced field on its own, with every line drawn twice (`double_lines`, `native/dsp/deinterlace.cpp`) and both fields on the same rows, so the picture moves by one frame line at 25 Hz. Kepyur's own `native/dsp/video.h` describes it. Measured in Nobair on 2026-12-10 (PAL): in every second field the first field line is black, so frame rows 0 and 1 flicker between black and picture; the bottom rows do not.
- **Tried in Nobair, not kept:** turning on `PictureOpts::smooth_lines` (a build-time patch) gave no difference the user could see; cropping one row at the top and bottom hid the bottom movement but not the top (it would need two rows). Both reverted; the shimmer is a known limitation.
- **Upstream option:** a setting for `smooth_lines` (`docs/DEVELOPMENT.md` says it "has no setting"), or drawing the second field half a line lower. Measure first whether either is visibly better on a large screen.
- **Specific to Nobair?** No, but more visible on a computer screen than on a phone.

## wifi-sdr and devourer

Nobair builds both unmodified on macOS (Apple clang, arm64), with no compatibility shims. First Archer T4U v3 test (2026-12-10): USB 3 at 40 MS/s works after the mode switch; inside the App Sandbox devourer cannot create its `/tmp` lock file and relies on the USB interface claim. Nothing to propose yet.
