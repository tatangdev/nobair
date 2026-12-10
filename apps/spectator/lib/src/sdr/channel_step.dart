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

ChannelPick _named(FpvChannel c) => (ref: ChannelRef(c.mhz.toDouble()), channel: c);

/// The channel one step from [current] in direction [dir] (+1 next, -1 previous), wrapping around.
///
/// With channels found by a scan ([pilots]), steps through those, in frequency order, so ‹ › flips between
/// the transmitters actually on air. Without, steps through [current]'s band (R1…R8, F1…F8, …). Nothing
/// watched yet: the first channel of the list.
ChannelPick? stepChannel({
  required WatchInfo? current,
  required List<Pilot> pilots,
  required int dir,
  FpvChannel? picked,
}) {
  if (pilots.isNotEmpty) {
    final list = [...pilots]..sort((a, b) => a.mhz.compareTo(b.mhz));
    ChannelPick found(Pilot p) => (ref: p.ref, channel: null);
    if (current == null) return found(list.first);
    final i = list.indexWhere((p) => (p.mhz - current.mhz).abs() < sameChannelMhz);
    if (i >= 0) {
      if (list.length == 1) return null; // the only one found is the one on screen
      return found(list[(i + dir) % list.length]);
    }
    // watching something the scan did not list: the nearest listed one in that direction
    final ahead = dir > 0 ? list.where((p) => p.mhz > current.mhz) : list.reversed.where((p) => p.mhz < current.mhz);
    return found(ahead.isNotEmpty ? ahead.first : (dir > 0 ? list.first : list.last));
  }
  final here = channelOf(current, picked: picked);
  final channels = band(here?.band ?? 'R');
  if (here == null) return _named(channels.first);
  final i = channels.indexWhere((c) => c.name == here.name);
  return _named(channels[((i < 0 ? 0 : i) + dir) % channels.length]);
}

/// The band of the channel being watched ('R' when nothing named is watched).
String currentBand(WatchInfo? current, {FpvChannel? picked}) => channelOf(current, picked: picked)?.band ?? 'R';

/// The same channel number in the next band (R → F → E → B → A → R), as a VTX or goggles band button does.
ChannelPick nextBand({required WatchInfo? current, FpvChannel? picked}) {
  final here = channelOf(current, picked: picked);
  final number = here?.number ?? 1;
  final next = bandOrder[(bandOrder.indexOf(here?.band ?? 'R') + 1) % bandOrder.length];
  return _named(band(next).firstWhere((c) => c.number == number));
}
