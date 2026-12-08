// SPDX-License-Identifier: GPL-2.0-or-later
// fpv_sdr_probe: open the SDR adapter through the bridge, report, close.
// Without an adapter it must fail cleanly with a readable message.
#include <cstdio>
#include "fpv_sdr.h"

int main() {
  FpvSdr *s = fpv_sdr_new(nullptr, nullptr);
  if (!s) { std::fprintf(stderr, "bridge init failed\n"); return 2; }
  char err[256] = {0};
  const int rc = fpv_sdr_open(s, err, sizeof err);
  char *st = fpv_sdr_status_json(s);
  std::printf("open=%d err=\"%s\"\nstatus=%s\n", rc, err, st);
  fpv_sdr_string_free(st);
  fpv_sdr_free(s);
  return rc == 0 ? 0 : 1;
}
