// SPDX-License-Identifier: GPL-2.0-or-later
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpv_spectator/src/receiver/models.dart';
import 'package:fpv_spectator/src/state/session.dart';
import 'package:fpv_spectator/src/ui/home_page.dart';

import 'fakes.dart';

Future<ProviderContainer> pump(WidgetTester t, FakeBackend backend) async {
  final overrides = await testOverrides(backend);
  await t.binding.setSurfaceSize(const Size(1280, 800));
  await t.pumpWidget(
    ProviderScope(
      overrides: overrides,
      child: MaterialApp(theme: ThemeData.dark(), home: const HomePage()),
    ),
  );
  await t.pump();
  return ProviderScope.containerOf(t.element(find.byType(HomePage)));
}

void main() {
  testWidgets('idle shows instructions and no video texture', (t) async {
    await pump(t, FakeBackend());
    expect(find.text('Not receiving'), findsOneWidget);
    expect(find.text('Stopped'), findsOneWidget);
    expect(find.byType(Texture), findsNothing);
  });

  testWidgets('start shows waiting, not connected', (t) async {
    final backend = FakeBackend();
    await pump(t, backend);
    await t.tap(find.byKey(const ValueKey('start-stop')));
    await t.pump();
    expect(backend.started, isNotNull);
    expect(find.text('Waiting for video'), findsOneWidget);
    expect(find.text('Stop'), findsOneWidget);
    expect(find.byType(Texture), findsNothing);
    // stop to cancel the poll timer
    await t.tap(find.byKey(const ValueKey('start-stop')));
    await t.pump();
  });

  testWidgets('playing shows the texture; signal loss hides it', (t) async {
    final backend = FakeBackend();
    final c = await pump(t, backend);
    backend.next = const SessionStatus(state: SessionState.playing, width: 1920, height: 1080);
    await t.tap(find.byKey(const ValueKey('start-stop')));
    await t.pump();
    expect(find.byType(Texture), findsOneWidget);
    expect(find.byKey(const ValueKey('overlay-title')), findsNothing);
    final ar = t.widget<AspectRatio>(
      find.ancestor(of: find.byType(Texture), matching: find.byType(AspectRatio)),
    );
    expect(ar.aspectRatio, closeTo(16 / 9, 1e-9));

    backend.next = const SessionStatus(state: SessionState.interrupted, msSinceDatagram: 1500);
    c.read(sessionProvider.notifier).refresh();
    await t.pump();
    expect(find.byType(Texture), findsNothing, reason: 'no frozen frame during signal loss');
    expect(find.text('Signal lost'), findsWidgets);
    c.read(sessionProvider.notifier).stop();
    await t.pump(const Duration(seconds: 4));
  });

  testWidgets('port conflict error is shown', (t) async {
    final backend = FakeBackend()..failWith = 'UDP port 3000 is already in use by another program';
    await pump(t, backend);
    await t.tap(find.byKey(const ValueKey('start-stop')));
    await t.pump();
    expect(find.text('Receiver error'), findsOneWidget);
    expect(find.textContaining('already in use'), findsOneWidget);
  });

  testWidgets('invalid port blocks start', (t) async {
    final backend = FakeBackend();
    await pump(t, backend);
    await t.enterText(find.byKey(const ValueKey('port-field')), '99999');
    await t.tap(find.byKey(const ValueKey('start-stop')));
    await t.pump();
    expect(backend.started, isNull);
    expect(find.text('Port must be 1-65535'), findsOneWidget);
  });

  testWidgets('custom port is used and persisted', (t) async {
    final backend = FakeBackend();
    await pump(t, backend);
    await t.enterText(find.byKey(const ValueKey('port-field')), '5600');
    await t.tap(find.byKey(const ValueKey('start-stop')));
    await t.pump();
    expect(backend.started?.port, 5600);
    await t.tap(find.byKey(const ValueKey('start-stop')));
    await t.pump();
  });

  testWidgets('diagnostics panel toggles and labels unmeasurable metrics', (t) async {
    await pump(t, FakeBackend());
    expect(find.byKey(const ValueKey('diagnostics-panel')), findsNothing);
    await t.tap(find.byKey(const ValueKey('diagnostics-toggle')));
    await t.pump();
    expect(find.byKey(const ValueKey('diagnostics-panel')), findsOneWidget);
    expect(find.textContaining('no sequence numbers'), findsOneWidget);
    expect(find.text('Unknown (no picture yet)'), findsOneWidget);
  });
}
