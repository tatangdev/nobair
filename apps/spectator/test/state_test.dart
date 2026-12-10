// SPDX-License-Identifier: GPL-2.0-or-later
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpv_spectator/src/receiver/models.dart';
import 'package:fpv_spectator/src/sdr/channels.dart' show channelNamed;
import 'package:fpv_spectator/src/sdr/sdr_models.dart';
import 'package:fpv_spectator/src/state/sdr_session.dart';
import 'package:fpv_spectator/src/state/session.dart';
import 'package:fpv_spectator/src/state/settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

void main() {
  test('settings persist across containers', () async {
    final c1 = ProviderContainer(overrides: await testOverrides(FakeBackend()));
    final n = c1.read(settingsProvider.notifier);
    await n.setReceiver(const ReceiverSettings(port: 5600, bindAddress: '192.168.77.2'));
    await n.setLayout(LayoutMode.pip);
    await n.setMainSource(Source.sdr);
    await n.setKeepLastFrame(false);
    await n.setSdr(const SdrSettings(diversity: Diversity.best, colourFilter: true));
    await n.rememberChannel(const ChannelRef(5695));
    c1.dispose();

    final p = await SharedPreferences.getInstance();
    final c2 = ProviderContainer(overrides: [sharedPreferencesProvider.overrideWithValue(p)]);
    final s = c2.read(settingsProvider);
    expect(s.receiver.port, 5600);
    expect(s.layout, LayoutMode.pip);
    expect(s.mainSource, Source.sdr);
    expect(s.keepLastFrame, isFalse);
    expect(s.sdr.diversity, Diversity.best);
    expect(s.sdr.colourFilter, isTrue);
    expect(s.lastChannel, const ChannelRef(5695));
    c2.dispose();
  });

  test('defaults: side by side, keep last frame, combine diversity, port 3000', () async {
    final c = ProviderContainer(
      overrides: await testOverrides(FakeBackend(), prefs: {'receiver.port': 0, 'sdr.recent': 'garbage'}),
    );
    final s = c.read(settingsProvider);
    expect(s.receiver.port, 3000);
    expect(s.layout, LayoutMode.sideBySide);
    expect(s.keepLastFrame, isTrue);
    expect(s.sdr.diversity, Diversity.combine);
    expect(s.recent, isEmpty);
    c.dispose();
  });

  test('recent channels: most recent first, unique, capped', () async {
    final c = ProviderContainer(overrides: await testOverrides(FakeBackend()));
    final n = c.read(settingsProvider.notifier);
    for (final m in [5658, 5695, 5732, 5769, 5806, 5843, 5695]) {
      await n.rememberChannel(ChannelRef(m.toDouble()));
    }
    final r = c.read(settingsProvider).recent.map((e) => e.mhz.round()).toList();
    expect(r, [5695, 5843, 5806, 5769, 5732]);
    c.dispose();
  });

  test('DJI start passes keep-last-frame and reports start errors', () async {
    final b = FakeBackend();
    final c = ProviderContainer(overrides: await testOverrides(b));
    c.read(sessionProvider.notifier).start();
    expect(b.keepLast, isTrue);
    c.read(sessionProvider.notifier).stop();
    b.failWith = 'UDP port 3000 is already in use';
    c.read(sessionProvider.notifier).start();
    expect(c.read(sessionProvider).error, contains('already in use'));
    c.dispose();
  });

  test('analog start watches last channel, otherwise scans; commands go through', () async {
    final sdr = FakeSdr();
    final c = ProviderContainer(overrides: await testOverrides(FakeBackend(), sdr: sdr));
    final ctl = c.read(sdrProvider.notifier);
    ctl.start();
    expect(sdr.startWatch, isNull, reason: 'no last channel: scan');
    ctl.stop();
    await c.read(settingsProvider.notifier).rememberChannel(const ChannelRef(5769));
    ctl.start();
    expect(sdr.startWatch, const ChannelRef(5769));
    ctl.scan();
    ctl.watch(const ChannelRef(5695));
    expect(sdr.calls, containsAllInOrder(['scan', 'watch:5695']));
    ctl.stop();
    c.dispose();
  });

  test('the picked channel name survives a restart (R7 and F8 are both 5880 MHz)', () async {
    final sdr = FakeSdr()..next = sdrLive(mhz: 5880, name: 'R7');
    final c = ProviderContainer(overrides: await testOverrides(FakeBackend(), sdr: sdr));
    final ctl = c.read(sdrProvider.notifier);
    ctl.start();
    ctl.refresh();
    ctl.watch(const ChannelRef(5880), channel: channelNamed('F8'));
    ctl.refresh();
    await Future<void>.delayed(Duration.zero);
    expect(c.read(settingsProvider).lastChannel?.name, 'F8');
    ctl.stop();
    ctl.start();
    expect(c.read(sdrProvider).picked?.name, 'F8');
    ctl.stop();
    c.dispose();
  });

  test('a locked channel with frames is remembered', () async {
    final sdr = FakeSdr()..next = sdrLive();
    final c = ProviderContainer(overrides: await testOverrides(FakeBackend(), sdr: sdr));
    c.read(sdrProvider.notifier).start();
    c.read(sdrProvider.notifier).refresh();
    await Future<void>.delayed(Duration.zero);
    expect(c.read(settingsProvider).lastChannel, const ChannelRef(5769));
    c.read(sdrProvider.notifier).stop();
    c.dispose();
  });

  group('tuning grace', () {
    late DateTime now;
    Future<(ProviderContainer, FakeSdr)> setUpSdr(SdrStatus first) async {
      now = DateTime(2026, 12, 10, 12);
      final sdr = FakeSdr()..next = first;
      final c = ProviderContainer(
        overrides: [
          ...await testOverrides(FakeBackend(), sdr: sdr),
          sdrClockProvider.overrideWithValue(() => now),
        ],
      );
      c.read(sdrProvider.notifier).start();
      return (c, sdr);
    }

    test('a new channel is tuning until it locks or 2 s pass', () async {
      final (c, sdr) = await setUpSdr(sdrLive(locked: false, mhz: 5917, name: 'R8'));
      final ctl = c.read(sdrProvider.notifier);
      ctl.refresh();
      expect(c.read(sdrProvider).tuning, isTrue);
      expect(c.read(sdrProvider).lockedSinceTune, isFalse);
      now = now.add(const Duration(milliseconds: 2100));
      ctl.refresh();
      expect(c.read(sdrProvider).tuning, isFalse);
      sdr.next = sdrLive(mhz: 5917, name: 'R8');
      ctl.refresh();
      expect(c.read(sdrProvider).lockedSinceTune, isTrue);
      sdr.next = sdrLive(locked: false, mhz: 5917, name: 'R8', ms: 2400);
      ctl.refresh();
      expect(c.read(sdrProvider).tuning, isFalse);
      expect(c.read(sdrProvider).lockedSinceTune, isTrue, reason: 'a drop after a lock is signal lost');
      ctl.stop();
      c.dispose();
    });

    test('a lock ends tuning at once', () async {
      final (c, sdr) = await setUpSdr(sdrLive(locked: false));
      final ctl = c.read(sdrProvider.notifier);
      ctl.refresh();
      sdr.next = sdrLive();
      ctl.refresh();
      expect(c.read(sdrProvider).tuning, isFalse);
      expect(c.read(sdrProvider).lockedSinceTune, isTrue);
      ctl.stop();
      c.dispose();
    });

    test('picking the channel already watched leaves the radio alone', () async {
      final (c, sdr) = await setUpSdr(sdrLive(mhz: 5917.69, name: 'R8'));
      final ctl = c.read(sdrProvider.notifier);
      ctl.refresh();
      ctl.watch(const ChannelRef(5917));
      expect(sdr.calls.where((x) => x.startsWith('watch')), isEmpty);
      expect(c.read(sdrProvider).tuning, isFalse);
      expect(c.read(sdrProvider).lockedSinceTune, isTrue);
      ctl.watch(const ChannelRef(5880));
      expect(sdr.calls, contains('watch:5880'), reason: 'another channel does tune');
      ctl.stop();
      c.dispose();
    });

    test('a second pick before the next poll starts from the channel just picked', () async {
      final (c, sdr) = await setUpSdr(sdrLive(mhz: 5658, name: 'R1'));
      final ctl = c.read(sdrProvider.notifier);
      ctl.refresh();
      // R1 → R2 → R1 within one poll: the radio must end on R1
      ctl.watch(const ChannelRef(5695));
      ctl.watch(const ChannelRef(5658));
      expect(sdr.calls.where((x) => x.startsWith('watch')), ['watch:5695', 'watch:5658']);
      expect(c.read(sdrProvider).status.radio!.watch!.mhz, 5658);
      ctl.stop();
      c.dispose();
    });

    test('diversity or colour filter changes watch the channel again (the decoder is rebuilt)', () async {
      final (c, sdr) = await setUpSdr(sdrLive(mhz: 5917, name: 'R8'));
      final ctl = c.read(sdrProvider.notifier);
      ctl.refresh();
      ctl.configure(const SdrSettings(diversity: Diversity.best, colourFilter: true));
      expect(sdr.calls, containsAllInOrder(['configure:best', 'watch:5917']));
      expect(c.read(sdrProvider).tuning, isTrue);
      await Future<void>.delayed(Duration.zero); // the setting is saved
      ctl.stop();
      c.dispose();
    });

    test('changing channel starts over', () async {
      final (c, sdr) = await setUpSdr(sdrLive(mhz: 5917, name: 'R8'));
      final ctl = c.read(sdrProvider.notifier);
      ctl.refresh();
      expect(c.read(sdrProvider).lockedSinceTune, isTrue);
      sdr.next = sdrLive(locked: false, mhz: 5880, name: 'R7');
      ctl.refresh();
      expect(c.read(sdrProvider).tuning, isTrue);
      expect(c.read(sdrProvider).lockedSinceTune, isFalse);
      now = now.add(const Duration(seconds: 3));
      sdr.next = sdrLive(mhz: 5880, name: 'R7');
      ctl.refresh();
      expect(c.read(sdrProvider).lockedSinceTune, isTrue);
      ctl.watch(const ChannelRef(5917));
      expect(c.read(sdrProvider).tuning, isTrue);
      expect(c.read(sdrProvider).lockedSinceTune, isFalse);
      ctl.stop();
      c.dispose();
    });
  });
}
