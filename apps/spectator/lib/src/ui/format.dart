// SPDX-License-Identifier: GPL-2.0-or-later
String fmtBitrate(double? bps) {
  if (bps == null) return '—';
  if (bps >= 1e6) return '${(bps / 1e6).toStringAsFixed(1)} Mbit/s';
  if (bps >= 1e3) return '${(bps / 1e3).toStringAsFixed(0)} kbit/s';
  return '${bps.toStringAsFixed(0)} bit/s';
}

String fmtBytes(int b) {
  if (b >= 1 << 30) return '${(b / (1 << 30)).toStringAsFixed(2)} GiB';
  if (b >= 1 << 20) return '${(b / (1 << 20)).toStringAsFixed(1)} MiB';
  if (b >= 1 << 10) return '${(b / (1 << 10)).toStringAsFixed(0)} KiB';
  return '$b B';
}

String fmtNum(double? v, {int digits = 1}) => v == null ? '—' : v.toStringAsFixed(digits);

String fmtMs(int? ms) {
  if (ms == null) return '—';
  if (ms >= 10000) return '${(ms / 1000).toStringAsFixed(0)} s';
  if (ms >= 1000) return '${(ms / 1000).toStringAsFixed(1)} s';
  return '$ms ms';
}
