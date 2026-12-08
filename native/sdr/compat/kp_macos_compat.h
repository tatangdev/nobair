/* SPDX-License-Identifier: GPL-2.0-or-later */
/* Force-included into Kepyur's radio sources when building for macOS.
 * Kepyur targets Linux/Android. macOS has no gettid(); Kepyur only uses it
 * to renice its own threads (setpriority(PRIO_PROCESS, tid, ...)). On macOS
 * PRIO_PROCESS takes a *process* id, so passing a thread id could renice an
 * unrelated process. Returning -1 makes that call fail harmlessly (ESRCH);
 * Kepyur logs "refused" and carries on with default priority. */
#pragma once
#include <sys/types.h>
static inline pid_t gettid(void) { return (pid_t)-1; }
