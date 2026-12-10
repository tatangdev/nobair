// SPDX-License-Identifier: GPL-2.0-or-later
import 'channels.dart';
import 'sdr_models.dart';

/// How close a frequency must be to count as the channel being watched (a scan tunes to the measured carrier,
/// e.g. 5917.69 for R8).
const sameChannelMhz = 1.5;

/// The channel one step from [current] in direction [dir] (+1 next, -1 previous), wrapping around.
///
/// With channels found by a scan ([pilots]), steps through those, in frequency order, so ‹ › flips between
/// the transmitters actually on air. Without, steps through [current]'s band (R1…R8, F1…F8, …), for the
/// system watched: HDZero only has R1–R8, F2 and F4. Nothing watched yet: the first channel of the list.
ChannelRef? stepChannel({
  required WatchInfo? current,
  required List<Pilot> pilots,
  required int dir,
  VideoSystem system = VideoSystem.analog,
}) {
  final sys = current?.system ?? system;
  if (pilots.isNotEmpty) {
    final list = [...pilots]..sort((a, b) => a.mhz.compareTo(b.mhz));
    if (current == null) return list.first.ref;
    final i = list.indexWhere((p) => p.system == current.system && (p.mhz - current.mhz).abs() < sameChannelMhz);
    if (i >= 0) {
      if (list.length == 1) return null; // the only one found is the one on screen
      return list[(i + dir) % list.length].ref;
    }
    // watching something the scan did not list: the nearest listed one in that direction
    final ahead = dir > 0 ? list.where((p) => p.mhz > current.mhz) : list.reversed.where((p) => p.mhz < current.mhz);
    return (ahead.isNotEmpty ? ahead.first : (dir > 0 ? list.first : list.last)).ref;
  }
  final here = current == null ? null : nearestChannel(current.mhz);
  var channels = band(here?.band ?? 'R').where((c) => c.supports(sys)).toList();
  if (channels.isEmpty) channels = band('R'); // (HDZero has no channels in E, B or A)
  if (here == null) return ChannelRef(channels.first.mhz.toDouble(), sys);
  final i = channels.indexWhere((c) => c.name == here.name);
  final next = channels[((i < 0 ? 0 : i) + dir) % channels.length];
  return ChannelRef(next.mhz.toDouble(), sys);
}
