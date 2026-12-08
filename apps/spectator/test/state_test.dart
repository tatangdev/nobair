// SPDX-License-Identifier: GPL-2.0-or-later
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpv_spectator/src/receiver/models.dart';
import 'package:fpv_spectator/src/state/session.dart';
import 'package:fpv_spectator/src/state/settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

void main() {
  test('settings persist across containers', () async {
    final backend = FakeBackend();
    final c1 = ProviderContainer(overrides: await testOverrides(backend));
    await c1
        .read(settingsProvider.notifier)
        .setReceiver(
          const ReceiverSettings(
            port: 5600,
            bindAddress: '192.168.77.2',
            sourceFilter: '192.168.77.1',
          ),
        );
    await c1.read(settingsProvider.notifier).toggleDiagnostics();
    c1.dispose();

    final p = await SharedPreferences.getInstance();
    final c2 = ProviderContainer(overrides: [sharedPreferencesProvider.overrideWithValue(p)]);
    final s = c2.read(settingsProvider);
    expect(s.receiver.port, 5600);
    expect(s.receiver.bindAddress, '192.168.77.2');
    expect(s.receiver.sourceFilter, '192.168.77.1');
    expect(s.showDiagnostics, isTrue);
    c2.dispose();
  });

  test('defaults to port 3000 and ignores a corrupt stored port', () async {
    final c = ProviderContainer(
      overrides: await testOverrides(FakeBackend(), prefs: {'receiver.port': 0}),
    );
    expect(c.read(settingsProvider).receiver.port, 3000);
    c.dispose();
  });

  test('start/stop lifecycle and start error', () async {
    final backend = FakeBackend();
    final c = ProviderContainer(overrides: await testOverrides(backend));
    final ctl = c.read(sessionProvider.notifier);

    ctl.start();
    expect(backend.started?.port, 3000);
    expect(c.read(sessionProvider).running, isTrue);
    expect(c.read(sessionProvider).state, SessionState.waiting);

    backend.next = const SessionStatus(state: SessionState.interrupted);
    ctl.refresh();
    expect(c.read(sessionProvider).state, SessionState.interrupted);

    ctl.stop();
    expect(backend.stops, 1);
    expect(c.read(sessionProvider).state, SessionState.idle);

    backend.failWith = 'UDP port 3000 is already in use';
    ctl.start();
    final v = c.read(sessionProvider);
    expect(v.running, isFalse);
    expect(v.state, SessionState.error);
    expect(v.error, contains('already in use'));
    c.dispose();
  });
}
