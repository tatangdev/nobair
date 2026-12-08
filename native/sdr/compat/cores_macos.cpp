// SPDX-License-Identifier: GPL-2.0-or-later
// macOS stand-in for Kepyur's radio/cores.cpp (Linux CPU affinity + cpufreq).
// macOS has no thread-to-core pinning API; the scheduler places threads.
// Same contract as Kepyur's __EMSCRIPTEN__ branch: no fastest core, nothing pinned.
#include "cores.h"

namespace kp {
int fastest_core(bool *alone) {
  if (alone) *alone = false;
  return -1;
}
bool keep_on_core(int) { return false; }
void any_core() {}
}  // namespace kp
