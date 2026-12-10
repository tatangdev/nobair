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
      stepChannel(current: watching(5917), pilots: const [], dir: 1)?.mhz,
      5658,
      reason: 'R8 -> R1',
    );
    expect(
      stepChannel(current: watching(5658), pilots: const [], dir: -1)?.mhz,
      5917,
      reason: 'R1 -> R8',
    );
    expect(
      stepChannel(current: watching(5800), pilots: const [], dir: 1)?.mhz,
      5820,
      reason: 'F4 -> F5',
    );
  });

  test('a scan-tuned carrier steps from its channel', () {
    expect(
      stepChannel(current: watching(5917.69), pilots: const [], dir: -1)?.mhz,
      5880,
      reason: 'R8 -> R7',
    );
  });

  test('HDZero steps only through its channels', () {
    final c = stepChannel(current: watching(5917, VideoSystem.hdzero), pilots: const [], dir: 1);
    expect(c?.mhz, 5658);
    expect(c?.system, VideoSystem.hdzero);
    final f = stepChannel(current: watching(5760, VideoSystem.hdzero), pilots: const [], dir: 1);
    expect(f?.mhz, 5800, reason: 'F2 -> F4');
  });

  test('with scan results, flips between what is on air, in frequency order', () {
    final pilots = [found(5917.69), found(5658.2), found(5800.4)];
    expect(stepChannel(current: watching(5917.69), pilots: pilots, dir: 1)?.mhz, 5658.2);
    expect(stepChannel(current: watching(5658.2), pilots: pilots, dir: 1)?.mhz, 5800.4);
    expect(stepChannel(current: watching(5658.2), pilots: pilots, dir: -1)?.mhz, 5917.69);
  });

  test('watching an unlisted channel goes to the nearest found one that way', () {
    final pilots = [found(5658), found(5917)];
    expect(stepChannel(current: watching(5800), pilots: pilots, dir: 1)?.mhz, 5917);
    expect(stepChannel(current: watching(5800), pilots: pilots, dir: -1)?.mhz, 5658);
  });

  test('the only channel found, already on screen: nowhere to step', () {
    expect(stepChannel(current: watching(5917.69), pilots: [found(5917.69)], dir: 1), isNull);
  });

  test('nothing watched: the first channel', () {
    expect(stepChannel(current: null, pilots: const [], dir: 1)?.mhz, 5658);
    expect(stepChannel(current: null, pilots: [found(5917), found(5800)], dir: 1)?.mhz, 5800);
  });
}
