// SPDX-License-Identifier: GPL-2.0-or-later
/// 5.8 GHz FPV channel table (bands R, F, E, B, A; channels 1–8), as in
/// Kepyur's manual-tune grid.
library;

class FpvChannel {
  const FpvChannel(this.band, this.number, this.mhz);
  final String band;
  final int number;
  final int mhz;
  String get name => '$band$number';
  double get hz => mhz * 1e6;
}

const bandOrder = ['R', 'F', 'E', 'B', 'A'];

const _table = <String, List<int>>{
  'R': [5658, 5695, 5732, 5769, 5806, 5843, 5880, 5917],
  'F': [5740, 5760, 5780, 5800, 5820, 5840, 5860, 5880],
  'E': [5705, 5685, 5665, 5645, 5885, 5905, 5925, 5945],
  'B': [5733, 5752, 5771, 5790, 5809, 5828, 5847, 5866],
  'A': [5865, 5845, 5825, 5805, 5785, 5765, 5745, 5725],
};

final List<FpvChannel> allChannels = [
  for (final b in bandOrder)
    for (var i = 0; i < 8; i++) FpvChannel(b, i + 1, _table[b]![i]),
];

/// The channel called [name] ('R8'), or null.
FpvChannel? channelNamed(String? name) {
  for (final c in allChannels) {
    if (c.name == name) return c;
  }
  return null;
}

List<FpvChannel> band(String b) => allChannels.where((c) => c.band == b).toList();

/// Nearest named channel within [maxOffMhz] (R first, as Kepyur lists it).
FpvChannel? nearestChannel(double mhz, {double maxOffMhz = 6}) {
  FpvChannel? best;
  var bestOff = double.infinity;
  for (final c in allChannels) {
    final off = (c.mhz - mhz).abs();
    if (off < bestOff - 1e-9) {
      best = c;
      bestOff = off;
    }
  }
  return bestOff <= maxOffMhz ? best : null;
}

String channelLabel(double mhz) {
  final c = nearestChannel(mhz);
  return c == null ? '${mhz.round()} MHz' : '${c.name} · ${mhz.round()} MHz';
}
