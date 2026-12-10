// SPDX-License-Identifier: GPL-2.0-or-later
import 'package:flutter_test/flutter_test.dart';
import 'package:fpv_spectator/src/sdr/channel_step.dart';
import 'package:fpv_spectator/src/sdr/channels.dart';
import 'package:fpv_spectator/src/sdr/sdr_models.dart';

WatchInfo watching(double mhz, [VideoSystem s = VideoSystem.analog]) => WatchInfo(system: s, mhz: mhz);
Pilot found(double mhz, [VideoSystem s = VideoSystem.analog]) => Pilot(system: s, mhz: mhz);

void main() {
  test('without scan results, steps through the band and wraps', () {
    expect(
      stepChannel(current: watching(5917), pilots: const [], dir: 1)?.ref.mhz,
      5658,
      reason: 'R8 -> R1',
    );
    expect(
      stepChannel(current: watching(5658), pilots: const [], dir: -1)?.ref.mhz,
      5917,
      reason: 'R1 -> R8',
    );
    expect(
      stepChannel(current: watching(5800), pilots: const [], dir: 1)?.ref.mhz,
      5820,
      reason: 'F4 -> F5',
    );
  });

  test('a scan-tuned carrier steps from its channel', () {
    expect(
      stepChannel(current: watching(5917.69), pilots: const [], dir: -1)?.ref.mhz,
      5880,
      reason: 'R8 -> R7',
    );
  });

  test('HDZero steps only through its channels', () {
    final c = stepChannel(current: watching(5917, VideoSystem.hdzero), pilots: const [], dir: 1);
    expect(c?.ref.mhz, 5658);
    expect(c?.ref.system, VideoSystem.hdzero);
    final f = stepChannel(current: watching(5760, VideoSystem.hdzero), pilots: const [], dir: 1);
    expect(f?.ref.mhz, 5800, reason: 'F2 -> F4');
  });

  test('with scan results, flips between what is on air, in frequency order', () {
    final pilots = [found(5917.69), found(5658.2), found(5800.4)];
    expect(stepChannel(current: watching(5917.69), pilots: pilots, dir: 1)?.ref.mhz, 5658.2);
    expect(stepChannel(current: watching(5658.2), pilots: pilots, dir: 1)?.ref.mhz, 5800.4);
    expect(stepChannel(current: watching(5658.2), pilots: pilots, dir: -1)?.ref.mhz, 5917.69);
  });

  test('watching an unlisted channel goes to the nearest found one that way', () {
    final pilots = [found(5658), found(5917)];
    expect(stepChannel(current: watching(5800), pilots: pilots, dir: 1)?.ref.mhz, 5917);
    expect(stepChannel(current: watching(5800), pilots: pilots, dir: -1)?.ref.mhz, 5658);
  });

  test('the only channel found, already on screen: nowhere to step', () {
    expect(stepChannel(current: watching(5917.69), pilots: [found(5917.69)], dir: 1), isNull);
  });

  test('nothing watched: the first channel', () {
    expect(stepChannel(current: null, pilots: const [], dir: 1)?.ref.mhz, 5658);
    expect(stepChannel(current: null, pilots: [found(5917), found(5800)], dir: 1)?.ref.mhz, 5800);
  });

  test('the band button keeps the channel number: R8 -> F8 -> E8 -> B8 -> A8 -> R8', () {
    var c = watching(5917.69);
    FpvChannel? picked;
    final seen = <String>[currentBand(c)];
    for (var k = 0; k < 5; k++) {
      final next = nextBand(current: c, picked: picked)!;
      c = watching(next.ref.mhz);
      picked = next.channel;
      seen.add(channelOf(c, picked: picked)!.name);
    }
    expect(seen, ['R', 'F8', 'E8', 'B8', 'A8', 'R8'], reason: 'F8 is 5880 MHz like R7: the pick tells them apart');
  });

  test('the band button on HDZero only offers R and F2 / F4', () {
    final f = nextBand(current: watching(5917, VideoSystem.hdzero));
    expect(f?.ref.mhz, 5760, reason: 'R8 -> F2 (F has no 8 for HDZero)');
    expect(nextBand(current: watching(5760, VideoSystem.hdzero))?.ref.mhz, 5695, reason: 'F2 -> R2 (same number)');
  });

  test('nothing named watched: band R, and the button goes to F1', () {
    expect(currentBand(null), 'R');
    expect(nextBand(current: null)?.ref.mhz, 5740);
  });

  test('stepping from F8 stays in band F, though 5880 MHz is also R7', () {
    final f8 = allChannels.firstWhere((c) => c.name == 'F8');
    expect(stepChannel(current: watching(5880), pilots: const [], dir: 1, picked: f8)?.channel?.name, 'F1');
    expect(
      stepChannel(current: watching(5880), pilots: const [], dir: 1)?.channel?.name,
      'R8',
      reason: 'unpicked: R7',
    );
  });
}
