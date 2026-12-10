// SPDX-License-Identifier: GPL-2.0-or-later
import 'channels.dart';
import 'sdr_models.dart';

/// How close a frequency must be to count as the channel being watched (a scan tunes to the measured carrier,
/// e.g. 5917.69 for R8).
const sameChannelMhz = 1.5;

/// A channel to tune: the frequency and, when it is a named one, which (5880 MHz is both R7 and F8).
typedef ChannelPick = ({ChannelRef ref, FpvChannel? channel});

/// The named channel being watched: [picked] (what the user chose) while it is the one on air, else the
/// nearest by frequency. Frequency alone cannot tell R7 from F8.
FpvChannel? channelOf(WatchInfo? current, {FpvChannel? picked}) {
  if (current == null) return null;
  if (picked != null && (picked.mhz - current.mhz).abs() < sameChannelMhz) return picked;
  return nearestChannel(current.mhz);
}

ChannelPick _named(FpvChannel c, VideoSystem sys) => (ref: ChannelRef(c.mhz.toDouble(), sys), channel: c);

/// The channel one step from [current] in direction [dir] (+1 next, -1 previous), wrapping around.
///
/// With channels found by a scan ([pilots]), steps through those, in frequency order, so ‹ › flips between
/// the transmitters actually on air. Without, steps through [current]'s band (R1…R8, F1…F8, …), for the
/// system watched: HDZero only has R1–R8, F2 and F4. Nothing watched yet: the first channel of the list.
ChannelPick? stepChannel({
  required WatchInfo? current,
  required List<Pilot> pilots,
  required int dir,
  FpvChannel? picked,
  VideoSystem system = VideoSystem.analog,
}) {
  final sys = current?.system ?? system;
  if (pilots.isNotEmpty) {
    final list = [...pilots]..sort((a, b) => a.mhz.compareTo(b.mhz));
    ChannelPick found(Pilot p) => (ref: p.ref, channel: null);
    if (current == null) return found(list.first);
    final i = list.indexWhere((p) => p.system == current.system && (p.mhz - current.mhz).abs() < sameChannelMhz);
    if (i >= 0) {
      if (list.length == 1) return null; // the only one found is the one on screen
      return found(list[(i + dir) % list.length]);
    }
    // watching something the scan did not list: the nearest listed one in that direction
    final ahead = dir > 0 ? list.where((p) => p.mhz > current.mhz) : list.reversed.where((p) => p.mhz < current.mhz);
    return found(ahead.isNotEmpty ? ahead.first : (dir > 0 ? list.first : list.last));
  }
  final here = channelOf(current, picked: picked);
  var channels = band(here?.band ?? 'R').where((c) => c.supports(sys)).toList();
  if (channels.isEmpty) channels = band('R'); // (HDZero has no channels in E, B or A)
  if (here == null) return _named(channels.first, sys);
  final i = channels.indexWhere((c) => c.name == here.name);
  return _named(channels[((i < 0 ? 0 : i) + dir) % channels.length], sys);
}

/// The band of the channel being watched ('R' when nothing named is watched).
String currentBand(WatchInfo? current, {FpvChannel? picked}) => channelOf(current, picked: picked)?.band ?? 'R';

/// The same channel number in the next band (R → F → E → B → A → R), as a VTX or goggles band button does.
/// Skips bands with no channel for the system watched; in a band without that number (HDZero's F2 and F4),
/// its first channel. Null when there is no other band (never for analog).
ChannelPick? nextBand({required WatchInfo? current, FpvChannel? picked, VideoSystem system = VideoSystem.analog}) {
  final sys = current?.system ?? system;
  final here = channelOf(current, picked: picked);
  final number = here?.number ?? 1;
  final from = bandOrder.indexOf(here?.band ?? 'R');
  for (var k = 1; k < bandOrder.length; k++) {
    final channels = band(bandOrder[(from + k) % bandOrder.length]).where((c) => c.supports(sys)).toList();
    if (channels.isEmpty) continue;
    return _named(channels.firstWhere((c) => c.number == number, orElse: () => channels.first), sys);
  }
  return null;
}
