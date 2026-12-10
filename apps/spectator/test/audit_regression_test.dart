// SPDX-License-Identifier: GPL-2.0-or-later
// Regression tests for the issues found in the independent app audit
// (2026-12-08). Each test reproduces a reported failure and asserts the fix.
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpv_spectator/src/receiver/models.dart';
import 'package:fpv_spectator/src/sdr/sdr_models.dart';
import 'package:fpv_spectator/src/state/sdr_session.dart';
import 'package:fpv_spectator/src/state/session.dart';
import 'package:fpv_spectator/src/state/settings.dart';
import 'package:fpv_spectator/src/state/ui_state.dart';
import 'package:fpv_spectator/src/ui/home_page.dart';
import 'package:fpv_spectator/src/ui/toolbar.dart';
import 'package:fpv_spectator/src/ui/theme.dart';

import 'fakes.dart';

final videoCalls = <String>[];

Future<ProviderContainer> pump(
  WidgetTester t,
  FakeBackend dji, {
  FakeSdr? sdr,
  Map<String, Object> prefs = const {},
}) async {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
    const MethodChannel('fpv_spectator/video'),
    (call) async {
      videoCalls.add(call.method);
      return call.method == 'isFullScreen' ? false : null;
    },
  );
  final overrides = await testOverrides(dji, sdr: sdr, prefs: prefs);
  await t.binding.setSurfaceSize(const Size(1440, 900));
  await t.pumpWidget(
    ProviderScope(
      overrides: overrides,
      child: MaterialApp(theme: buildTheme(), home: const HomePage()),
    ),
  );
  await t.pump();
  return ProviderScope.containerOf(t.element(find.byType(HomePage)));
}

Future<void> settle(WidgetTester t, ProviderContainer c) async {
  c.read(sessionProvider.notifier).refresh();
  c.read(sdrProvider.notifier).refresh();
  await t.pump();
  await t.pump();
  await t.pump(const Duration(seconds: 1));
}

Future<void> stopAll(WidgetTester t, ProviderContainer c) async {
  c.read(sessionProvider.notifier).stop();
  c.read(sdrProvider.notifier).stop();
  await t.pump(const Duration(seconds: 4));
}

Map<String, Object?> pilot(String name, double mhz) => {
  'kind': 'analog',
  'mhz': mhz,
  'name': name,
  'std': 'NTSC',
  'bars': 3,
  'age_s': 0,
};

void main() {
  setUp(videoCalls.clear);

  testWidgets('toolbar buttons act on the first frame; a small drag does not drag the window', (t) async {
    final c = await pump(t, FakeBackend());
    final settings = find.byTooltip('Settings (⌘,)');
    await t.tap(settings);
    await t.pump(const Duration(milliseconds: 50));
    expect(c.read(panelProvider), Panel.settings, reason: 'no double-tap delay');
    c.read(panelProvider.notifier).close();
    await t.pump(const Duration(seconds: 1));
    final g = await t.startGesture(t.getCenter(settings), kind: PointerDeviceKind.mouse);
    await g.moveBy(const Offset(3, 0));
    await g.up();
    await t.pump(const Duration(milliseconds: 100));
    expect(c.read(panelProvider), Panel.settings);
    expect(videoCalls, isNot(contains('startWindowDrag')));
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('existing channel rows keep their state when a pilot is inserted above', (t) async {
    final sdr = FakeSdr()
      ..next = SdrStatus.fromJson({
        'phase': 'ready',
        'radio': {
          'mode': 'scan',
          'pilots': [pilot('F4', 5800), pilot('F8', 5880)],
        },
      });
    final c = await pump(t, FakeBackend(), sdr: sdr);
    c.read(sdrProvider.notifier).start();
    await settle(t, c);
    c.read(panelProvider.notifier).open(Panel.channels);
    await t.pump();
    await t.pump(const Duration(seconds: 2));
    Opacity rowOpacity() =>
        t.widget<Opacity>(find.ancestor(of: find.text('F8 · 5880 MHz'), matching: find.byType(Opacity)).first);
    expect(rowOpacity().opacity, 1);
    sdr.next = SdrStatus.fromJson({
      'phase': 'ready',
      'radio': {
        'mode': 'scan',
        'pilots': [pilot('R1', 5658), pilot('F4', 5800), pilot('F8', 5880)],
      },
    });
    c.read(sdrProvider.notifier).refresh();
    await t.pump();
    expect(rowOpacity().opacity, 1, reason: 'no replayed entrance for an existing row');
    await stopAll(t, c);
  });

  testWidgets('Esc closes Settings while the DJI port field has focus', (t) async {
    final c = await pump(t, FakeBackend());
    c.read(panelProvider.notifier).open(Panel.settings);
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    await t.tap(
      find
          .descendant(of: find.byKey(const ValueKey('settings-sheet')), matching: find.text('DJI · Cosmostreamer'))
          .first,
    );
    await t.pump(const Duration(seconds: 1));
    await t.tap(find.byKey(const ValueKey('port-field')));
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pump();
    expect(c.read(panelProvider), Panel.none);
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('the layout switcher works out of the box, with nothing running', (t) async {
    final c = await pump(t, FakeBackend());
    await t.tap(find.text('PiP'));
    await t.pump(const Duration(seconds: 1));
    expect(c.read(settingsProvider).layout, LayoutMode.pip);
    await t.tap(find.text('Single'));
    await t.pump(const Duration(seconds: 1));
    expect(c.read(settingsProvider).layout, LayoutMode.single);
    expect(find.byKey(const ValueKey('mini-sdr')), findsNothing, reason: 'Single shows the main feed only');
  });

  testWidgets('a wrongly typed saved preference falls back to defaults', (t) async {
    final c = await pump(t, FakeBackend(), prefs: {'receiver.port': 'not-a-number'});
    expect(t.takeException(), isNull);
    expect(c.read(settingsProvider).receiver.port, 3000);
  });

  testWidgets('channels panel tolerates a ready receiver without radio status', (t) async {
    final sdr = FakeSdr()..next = SdrStatus.fromJson({'phase': 'ready'});
    final c = await pump(t, FakeBackend(), sdr: sdr);
    c.read(sdrProvider.notifier).start();
    await settle(t, c);
    c.read(panelProvider.notifier).open(Panel.channels);
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(t.takeException(), isNull);
    await stopAll(t, c);
  });

  testWidgets('stopping the analog receiver closes Tune manually', (t) async {
    final sdr = FakeSdr()..next = sdrLive();
    final c = await pump(t, FakeBackend(), sdr: sdr);
    c.read(sdrProvider.notifier).start();
    await settle(t, c);
    await c.read(settingsProvider.notifier).setMainSource(Source.sdr);
    c.read(panelProvider.notifier).open(Panel.tune);
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    c.read(sdrProvider.notifier).stop();
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(c.read(panelProvider), Panel.none);
    await t.pump(const Duration(seconds: 4));
  });

  testWidgets('a command error while running is shown in the Channels panel', (t) async {
    final sdr = FakeSdr()..next = sdrLive();
    final c = await pump(t, FakeBackend(), sdr: sdr);
    c.read(sdrProvider.notifier).start();
    await settle(t, c);
    c.read(panelProvider.notifier).open(Panel.channels);
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    sdr.failNext = 'adapter busy';
    c.read(sdrProvider.notifier).scan();
    await t.pump();
    expect(find.byKey(const ValueKey('channels-error')), findsOneWidget);
    expect(find.text('adapter busy'), findsWidgets);
    await stopAll(t, c);
  });

  testWidgets('toolbar auto-hides when a source goes live after the idle timer', (t) async {
    final dji = FakeBackend();
    final c = await pump(t, dji);
    c.read(sessionProvider.notifier).start();
    await settle(t, c);
    await t.pump(const Duration(seconds: 5)); // idle timer fired while only waiting
    dji.next = const SessionStatus(state: SessionState.playing, width: 1920, height: 1080);
    await settle(t, c);
    await t.pump(const Duration(seconds: 4));
    final op = t.widget<AnimatedOpacity>(
      find.ancestor(of: find.text('Nobair'), matching: find.byType(AnimatedOpacity)).first,
    );
    expect(op.opacity, 0, reason: 'toolbar hidden after going live with no input');
    await stopAll(t, c);
  });

  testWidgets('Space on an empty screen starts the saved main source', (t) async {
    final sdr = FakeSdr();
    final c = await pump(t, FakeBackend(), sdr: sdr, prefs: {'ui.mainSource': 'sdr'});
    await t.sendKeyEvent(LogicalKeyboardKey.space);
    await t.pump();
    expect(c.read(sdrProvider).running, isTrue);
    expect(c.read(sessionProvider).running, isFalse);
    await stopAll(t, c);
  });

  testWidgets('a failed manual tune keeps Channels open with the error', (t) async {
    final sdr = FakeSdr()..next = sdrLive();
    final c = await pump(t, FakeBackend(), sdr: sdr);
    c.read(sdrProvider.notifier).start();
    await settle(t, c);
    c.read(panelProvider.notifier).open(Panel.tune);
    await t.pump(const Duration(seconds: 1));
    sdr.failNext = 'tune failed';
    await t.tap(find.byKey(const ValueKey('cell-R8')));
    await t.pump(const Duration(seconds: 1));
    expect(c.read(panelProvider), Panel.channels);
    expect(find.byKey(const ValueKey('channels-error')), findsOneWidget);
    await stopAll(t, c);
  });

  testWidgets('a typed DJI port is used even if Settings is closed with Esc', (t) async {
    final c = await pump(t, FakeBackend());
    c.read(panelProvider.notifier).open(Panel.settings);
    await t.pump(const Duration(seconds: 1));
    await t.tap(
      find
          .descendant(of: find.byKey(const ValueKey('settings-sheet')), matching: find.text('DJI · Cosmostreamer'))
          .first,
    );
    await t.pump(const Duration(seconds: 1));
    await t.enterText(find.byKey(const ValueKey('port-field')), '3001');
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pump(const Duration(seconds: 1));
    expect(c.read(settingsProvider).receiver.port, 3001);
  });

  testWidgets('a DJI field error goes away once the value is fixed', (t) async {
    final c = await pump(t, FakeBackend());
    c.read(panelProvider.notifier).open(Panel.settings);
    await t.pump(const Duration(seconds: 1));
    await t.tap(
      find
          .descendant(of: find.byKey(const ValueKey('settings-sheet')), matching: find.text('DJI · Cosmostreamer'))
          .first,
    );
    await t.pump(const Duration(seconds: 1));
    final port = find.byKey(const ValueKey('port-field'));
    await t.enterText(port, '0');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pump(const Duration(seconds: 1));
    expect(find.text('Port must be 1-65535'), findsOneWidget);
    await t.enterText(port, '3001');
    await t.pump();
    await t.pump(const Duration(seconds: 1)); // the error fades out
    expect(c.read(settingsProvider).receiver.port, 3001);
    expect(t.widget<TextField>(port).decoration?.errorText, isNull);
    expect(find.text('Port must be 1-65535'), findsNothing);
  });

  testWidgets('a weak analog feed still lets the toolbar auto-hide', (t) async {
    final sdr = FakeSdr()..next = sdrLive(bars: 1);
    final c = await pump(t, FakeBackend(), sdr: sdr);
    c.read(sdrProvider.notifier).start();
    await settle(t, c);
    await t.pump(const Duration(seconds: 4));
    final op = t.widget<AnimatedOpacity>(
      find.ancestor(of: find.text('Nobair'), matching: find.byType(AnimatedOpacity)).first,
    );
    expect(op.opacity, 0, reason: 'weak is still video playing');
    await stopAll(t, c);
  });

  group('focus fullscreen (F)', () {
    Future<void> fullScreenChanged(WidgetTester t, bool fs) async {
      await t.binding.defaultBinaryMessenger.handlePlatformMessage(
        'fpv_spectator/video',
        const StandardMethodCodec().encodeMethodCall(MethodCall('fullScreenChanged', fs)),
        (_) {},
      );
      await t.pump();
    }

    Future<ProviderContainer> bothLive(WidgetTester t) async {
      final dji = FakeBackend()..next = const SessionStatus(state: SessionState.playing, width: 1920, height: 1080);
      final c = await pump(t, dji, sdr: FakeSdr()..next = sdrLive());
      c.read(sessionProvider.notifier).start();
      c.read(sdrProvider.notifier).start();
      await settle(t, c);
      videoCalls.clear();
      return c;
    }

    testWidgets('F shows the main feed alone, edge to edge; F again restores', (t) async {
      final c = await bothLive(t);
      await t.sendKeyEvent(LogicalKeyboardKey.keyF);
      expect(c.read(focusProvider), Source.dji);
      expect(videoCalls, ['toggleFullScreen'], reason: 'a windowed app goes fullscreen');
      await fullScreenChanged(t, true);
      await t.pump(const Duration(seconds: 1));
      expect(t.getSize(find.byKey(const ValueKey('tile-dji'))), const Size(1440, 900));
      final toolbar = t.widget<AnimatedOpacity>(
        find.ancestor(of: find.byType(AppToolbar), matching: find.byType(AnimatedOpacity)).first,
      );
      expect(toolbar.opacity, 0);
      await t.sendKeyEvent(LogicalKeyboardKey.keyF);
      expect(c.read(focusProvider), isNull);
      expect(videoCalls, ['toggleFullScreen', 'toggleFullScreen'], reason: 'and back to a window');
      await fullScreenChanged(t, false);
      await stopAll(t, c);
    });

    testWidgets('Esc leaves focus; a window already fullscreen stays fullscreen', (t) async {
      final c = await bothLive(t);
      await fullScreenChanged(t, true);
      await t.sendKeyEvent(LogicalKeyboardKey.keyF);
      expect(c.read(focusProvider), Source.dji);
      expect(videoCalls, isEmpty);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      expect(c.read(focusProvider), isNull);
      expect(videoCalls, isEmpty);
      await stopAll(t, c);
    });

    testWidgets('leaving fullscreen another way, or the feed stopping, ends focus', (t) async {
      final c = await bothLive(t);
      await t.sendKeyEvent(LogicalKeyboardKey.keyF);
      await fullScreenChanged(t, true);
      await fullScreenChanged(t, false);
      expect(c.read(focusProvider), isNull);
      await t.sendKeyEvent(LogicalKeyboardKey.keyF);
      expect(c.read(focusProvider), Source.dji);
      c.read(sessionProvider.notifier).stop();
      await t.pump();
      await t.pump();
      expect(c.read(focusProvider), isNull);
      await stopAll(t, c);
    });

    testWidgets('the tile fullscreen button shows that feed alone, and exits', (t) async {
      final c = await bothLive(t);
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(t.getCenter(find.byKey(const ValueKey('tile-sdr'))));
      await t.pump(const Duration(milliseconds: 500));
      await t.tap(find.byKey(const ValueKey('fullscreen-sdr')));
      await t.pump();
      expect(c.read(focusProvider), Source.sdr);
      expect(c.read(settingsProvider).layout, LayoutMode.sideBySide, reason: 'the layout is left as it was');
      await fullScreenChanged(t, true);
      await t.pump(const Duration(seconds: 1));
      await mouse.moveTo(t.getCenter(find.byKey(const ValueKey('tile-sdr'))) + const Offset(5, 5));
      await t.pump(const Duration(milliseconds: 500));
      await t.tap(find.byKey(const ValueKey('fullscreen-sdr')));
      await t.pump();
      expect(c.read(focusProvider), isNull);
      await stopAll(t, c);
    });

    testWidgets('PiP: no swap button; a click on the inset swaps', (t) async {
      final c = await bothLive(t);
      await c.read(settingsProvider.notifier).setLayout(LayoutMode.pip);
      await t.pump(const Duration(seconds: 1));
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(const Offset(400, 400)); // over the large feed
      await t.pump(const Duration(milliseconds: 500));
      expect(find.byTooltip('Swap feeds (X)'), findsOneWidget, reason: 'only the inset offers it');
      expect(c.read(settingsProvider).mainSource, Source.dji);
      await t.tap(find.byKey(const ValueKey('inset-sdr')));
      await t.pump(const Duration(seconds: 1));
      expect(c.read(settingsProvider).mainSource, Source.sdr);
      await stopAll(t, c);
    });

    testWidgets('Single: the swap button shows the other feed', (t) async {
      final c = await bothLive(t);
      await c.read(settingsProvider.notifier).setLayout(LayoutMode.single);
      await t.pump(const Duration(seconds: 1));
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(const Offset(700, 450));
      await t.pump(const Duration(milliseconds: 500));
      expect(c.read(settingsProvider).mainSource, Source.dji);
      await t.tap(find.byTooltip('Show analog (X)'));
      await t.pump(const Duration(seconds: 1));
      expect(c.read(settingsProvider).mainSource, Source.sdr);
      await mouse.moveTo(const Offset(705, 455));
      await t.pump(const Duration(milliseconds: 500));
      expect(find.byTooltip('Show DJI (X)'), findsOneWidget);
      await stopAll(t, c);
    });

    testWidgets('double-clicking a tile shows that feed alone', (t) async {
      final c = await bothLive(t);
      final tile = find.byKey(const ValueKey('tile-sdr'));
      await t.tap(tile);
      await t.pump(const Duration(milliseconds: 50));
      await t.tap(tile);
      await t.pump(const Duration(milliseconds: 400));
      expect(c.read(focusProvider), Source.sdr);
      await stopAll(t, c);
    });

    testWidgets('F then Esc before the window is fullscreen still returns to a window', (t) async {
      final c = await bothLive(t);
      await t.sendKeyEvent(LogicalKeyboardKey.keyF);
      await t.sendKeyEvent(LogicalKeyboardKey.escape); // macOS is still animating into fullscreen
      expect(c.read(focusProvider), isNull);
      expect(videoCalls, ['toggleFullScreen']);
      await fullScreenChanged(t, true);
      expect(videoCalls, ['toggleFullScreen', 'toggleFullScreen'], reason: 'out again once it got there');
      await fullScreenChanged(t, false);
      await stopAll(t, c);
    });

    testWidgets('in fullscreen X does not swap hidden feeds and Space toggles the feed shown', (t) async {
      final c = await bothLive(t);
      await t.sendKeyEvent(LogicalKeyboardKey.keyF);
      await fullScreenChanged(t, true);
      c.read(focusProvider.notifier).focus(Source.sdr);
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.keyX);
      expect(c.read(settingsProvider).mainSource, Source.dji, reason: 'X does nothing in fullscreen');
      await t.sendKeyEvent(LogicalKeyboardKey.space);
      expect(c.read(sdrProvider).running, isFalse, reason: 'the feed on screen');
      expect(c.read(sessionProvider).running, isTrue);
      await stopAll(t, c);
    });

    testWidgets('two quick clicks on a tile control are not a double-click', (t) async {
      final c = await bothLive(t);
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(t.getCenter(find.byKey(const ValueKey('tile-sdr'))));
      await t.pump(const Duration(milliseconds: 500));
      final next = find.byKey(const ValueKey('quick-next'));
      await t.tap(next);
      await t.pump(const Duration(milliseconds: 50));
      await t.tap(next);
      await t.pump(const Duration(milliseconds: 400));
      expect(c.read(focusProvider), isNull);
      final sdr = c.read(sdrBackendProvider) as FakeSdr;
      expect(sdr.calls.where((x) => x.startsWith('watch')), [
        'watch:5806',
        'watch:5843',
      ], reason: 'R4 -> R5 -> R6: the second click steps from the first');
      await stopAll(t, c);
    });

    testWidgets('hidden tile buttons take no clicks', (t) async {
      final c = await bothLive(t);
      // the mouse is over the tile but the controls have auto-hidden
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(t.getCenter(find.byKey(const ValueKey('tile-sdr'))));
      await t.pump(const Duration(seconds: 4));
      await t.tap(find.byKey(const ValueKey('fullscreen-sdr')), warnIfMissed: false);
      await t.pump(const Duration(milliseconds: 400));
      expect(c.read(focusProvider), isNull);
      expect(videoCalls, isEmpty);
      await stopAll(t, c);
    });
  });

  testWidgets('a failed DJI start offers no fullscreen or diagnostics', (t) async {
    final c = await pump(t, FakeBackend()..failWith = 'UDP port 3000 is already in use');
    c.read(sessionProvider.notifier).start();
    await t.pump();
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(t.getCenter(find.byKey(const ValueKey('tile-dji'))));
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('Receiver error'), findsOneWidget);
    expect(find.byKey(const ValueKey('fullscreen-dji')), findsNothing);
    expect(find.byTooltip('Diagnostics for this feed'), findsNothing);
  });

  testWidgets('a feed that is not on screen does not auto-hide the controls', (t) async {
    // Single, analog shown and off; DJI live but hidden
    final dji = FakeBackend()..next = const SessionStatus(state: SessionState.playing, width: 1920, height: 1080);
    final c = await pump(t, dji, prefs: {'ui.layout': 'single', 'ui.mainSource': 'sdr'});
    expect(c.read(settingsProvider).layout, LayoutMode.single);
    expect(c.read(settingsProvider).mainSource, Source.sdr);
    c.read(sessionProvider.notifier).start();
    await settle(t, c);
    await t.pump(const Duration(seconds: 4));
    final op = t.widget<AnimatedOpacity>(
      find.ancestor(of: find.text('Nobair'), matching: find.byType(AnimatedOpacity)).first,
    );
    expect(op.opacity, 1);
    await stopAll(t, c);
  });

  testWidgets('opening diagnostics does not move the quick bar', (t) async {
    final sdr = FakeSdr()..next = sdrLive(mhz: 5917, name: 'R8');
    final c = await pump(t, FakeBackend(), sdr: sdr);
    c.read(sdrProvider.notifier).start();
    await settle(t, c);
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(t.getCenter(find.byKey(const ValueKey('tile-sdr'))));
    await t.pump(const Duration(milliseconds: 500));
    final before = t.getCenter(find.byKey(const ValueKey('sdr-quick-bar')));
    c.read(settingsProvider.notifier).toggleDiagnosticsFor(Source.sdr);
    await t.pump(const Duration(seconds: 1));
    expect(t.getCenter(find.byKey(const ValueKey('sdr-quick-bar'))), before);
    // what shows of the panel: its scroll view (the content scrolls inside it)
    final panel = t.getRect(
      find
          .ancestor(of: find.byKey(const ValueKey('diagnostics-sdr')), matching: find.byType(SingleChildScrollView))
          .first,
    );
    final bar = t.getRect(find.byKey(const ValueKey('sdr-quick-bar')));
    expect(panel.overlaps(bar), isFalse, reason: 'the panel ends above the bar');
    await stopAll(t, c);
  });

  testWidgets('the analog tile has quick scan and channel controls, shown on hover', (t) async {
    final sdr = FakeSdr()..next = sdrLive(mhz: 5917, name: 'R8');
    final c = await pump(t, FakeBackend(), sdr: sdr);
    c.read(sdrProvider.notifier).start();
    await settle(t, c);
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(t.getCenter(find.byKey(const ValueKey('tile-sdr'))));
    await t.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const ValueKey('sdr-quick-bar')), findsOneWidget);
    expect(find.text('5917 MHz'), findsOneWidget, reason: 'the bar shows the frequency');
    expect(find.text('Analog · R8'), findsOneWidget, reason: 'the badge names the channel');
    await t.tap(find.byKey(const ValueKey('quick-next')));
    expect(sdr.calls.last, 'watch:5658', reason: 'R8 -> R1 in the band');
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.byKey(const ValueKey('quick-scan')));
    expect(sdr.calls.last, equals('scan'));
    expect(find.descendant(of: find.byKey(const ValueKey('quick-band')), matching: find.text('R')), findsOneWidget);
    sdr.next = sdrLive(mhz: 5917, name: 'R8');
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.byKey(const ValueKey('quick-band')));
    expect(sdr.calls.last, 'watch:5880', reason: 'R8 -> F8');
    expect(find.byKey(const ValueKey('quick-channels')), findsNothing);
    await t.tap(find.byKey(const ValueKey('quick-channel')));
    await t.pump();
    expect(c.read(panelProvider), Panel.channels);
    await stopAll(t, c);
  });
}
