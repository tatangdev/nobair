// SPDX-License-Identifier: GPL-2.0-or-later
import 'package:flutter/gestures.dart' show PointerDeviceKind;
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
import 'package:fpv_spectator/src/ui/theme.dart';

import 'fakes.dart';

Future<ProviderContainer> pump(
  WidgetTester t,
  FakeBackend dji, {
  FakeSdr? sdr,
  Map<String, Object> prefs = const {},
}) async {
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
  await t.pump(); // texture ids resolve asynchronously
  await t.pump(const Duration(seconds: 1)); // let transitions finish
}

/// Open a panel and let its slide/rise finish.
Future<void> openPanel(WidgetTester t, ProviderContainer c, Panel p) async {
  c.read(panelProvider.notifier).open(p);
  await t.pump();
  await t.pump(const Duration(seconds: 1));
}

Future<void> stopAll(WidgetTester t, ProviderContainer c) async {
  c.read(sessionProvider.notifier).stop();
  c.read(sdrProvider.notifier).stop();
  await t.pump(const Duration(seconds: 4));
}

void main() {
  testWidgets('out of the box both cards are laid out, each with its own start control', (t) async {
    await pump(t, FakeBackend());
    expect(find.byKey(const ValueKey('tile-dji')), findsOneWidget);
    expect(find.byKey(const ValueKey('tile-sdr')), findsOneWidget);
    expect(find.byKey(const ValueKey('card-toggle-dji')), findsOneWidget);
    expect(find.byKey(const ValueKey('card-toggle-sdr')), findsOneWidget);
    expect(find.byKey(const ValueKey('sources-button')), findsNothing);
    // the toolbar does not repeat the cards' own buttons
    expect(find.byTooltip('Diagnostics (D)'), findsNothing);
    expect(find.byTooltip('Fullscreen (F)'), findsNothing);
    expect(find.byType(Texture), findsNothing);
    // one control per off card: no second Start in the middle, no "Off" pill beside the control
    expect(find.text('Start'), findsNothing, reason: 'both cards use their switch, nothing else starts them');
    expect(find.byIcon(Icons.play_arrow_rounded), findsNothing);
    expect(find.byKey(const ValueKey('pill-off')), findsNothing);
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('the analog card switch turns the receiver on and off', (t) async {
    final c = await pump(t, FakeBackend(), sdr: FakeSdr()..next = sdrLive());
    await t.tap(find.byKey(const ValueKey('card-toggle-sdr')));
    await t.pump();
    expect(c.read(sdrProvider).running, isTrue);
    await settle(t, c);
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(t.getCenter(find.byKey(const ValueKey('tile-sdr'))));
    await t.pump(const Duration(milliseconds: 500));
    await t.tap(find.byKey(const ValueKey('card-toggle-sdr')));
    await t.pump();
    expect(c.read(sdrProvider).running, isFalse);
    await stopAll(t, c);
  });

  testWidgets('starting DJI shows a waiting tile, not live', (t) async {
    final dji = FakeBackend();
    final c = await pump(t, dji);
    await t.tap(find.byKey(const ValueKey('card-toggle-dji')));
    await t.pump();
    expect(dji.started, isNotNull);
    expect(find.byKey(const ValueKey('tile-dji')), findsOneWidget);
    expect(find.text('Waiting for video'), findsOneWidget);
    expect(find.byKey(const ValueKey('pill-waiting')), findsNothing, reason: 'the title says it once');
    expect(find.byType(Texture), findsNothing);
    await stopAll(t, c);
  });

  testWidgets('two sources: side by side by default, both tiles live', (t) async {
    final dji = FakeBackend()
      ..next = const SessionStatus(state: SessionState.playing, width: 1920, height: 1080, decodedFps: 60);
    final sdr = FakeSdr()..next = sdrLive();
    final c = await pump(t, dji, sdr: sdr);
    c.read(sessionProvider.notifier).start();
    c.read(sdrProvider.notifier).start();
    await settle(t, c);
    expect(find.byKey(const ValueKey('tile-dji')), findsOneWidget);
    expect(find.byKey(const ValueKey('tile-sdr')), findsOneWidget);
    expect(find.byKey(const ValueKey('texture-dji')), findsOneWidget);
    expect(find.byKey(const ValueKey('texture-sdr')), findsOneWidget);
    expect(find.textContaining('dB'), findsNothing, reason: 'link numbers are in Diagnostics, not on the video');
    await stopAll(t, c);
  });

  testWidgets('signal lost keeps the last frame dimmed and labelled', (t) async {
    final dji = FakeBackend()
      ..next = const SessionStatus(state: SessionState.interrupted, msSinceDatagram: 2400, decodedFrames: 120);
    final c = await pump(t, dji);
    c.read(sessionProvider.notifier).start();
    await settle(t, c);
    expect(find.byKey(const ValueKey('pill-lost')), findsNothing, reason: 'the title says it once');
    expect(find.byKey(const ValueKey('tile-title-dji')), findsOneWidget);
    final op = t.widget<AnimatedOpacity>(
      find.ancestor(of: find.byKey(const ValueKey('texture-dji')), matching: find.byType(AnimatedOpacity)).first,
    );
    expect(op.opacity, closeTo(0.35, 1e-9));
    await stopAll(t, c);
  });

  testWidgets('port conflict error is shown on the tile', (t) async {
    final dji = FakeBackend()..failWith = 'UDP port 3000 is already in use by another program';
    await pump(t, dji);
    await t.tap(find.byKey(const ValueKey('card-toggle-dji')));
    await t.pump();
    expect(find.textContaining('already in use'), findsWidgets);
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('channels panel lists pilots and tuning one watches it', (t) async {
    final sdr = FakeSdr()
      ..next = sdrLive(
        pilots: [
          {'kind': 'analog', 'mhz': 5695.0, 'name': 'R2', 'std': 'NTSC', 'bars': 4, 'age_s': 0},
          {'kind': 'analog', 'mhz': 5800.0, 'name': 'F4', 'std': 'PAL', 'bars': 1, 'age_s': 0},
        ],
      );
    final c = await pump(t, FakeBackend(), sdr: sdr);
    c.read(sdrProvider.notifier).start();
    await settle(t, c);
    await openPanel(t, c, Panel.channels);
    expect(find.byKey(const ValueKey('channels-panel')), findsOneWidget);
    expect(find.text('R2 · 5695 MHz'), findsOneWidget);
    expect(find.text('NTSC'), findsOneWidget);
    expect(find.text('PAL'), findsOneWidget);
    await t.tap(find.text('R2 · 5695 MHz'));
    await t.pump(const Duration(seconds: 1));
    expect(sdr.calls, contains('watch:5695'));
    expect(c.read(panelProvider), Panel.none);
    await stopAll(t, c);
  });

  testWidgets('tune manually has every channel and no video-system choice', (t) async {
    final sdr = FakeSdr()..next = sdrLive();
    final c = await pump(t, FakeBackend(), sdr: sdr);
    c.read(sdrProvider.notifier).start();
    await settle(t, c);
    await openPanel(t, c, Panel.tune);
    expect(find.byKey(const ValueKey('video-system')), findsNothing);
    expect(find.text('HDZero'), findsNothing);
    await t.tap(find.byKey(const ValueKey('cell-E1')));
    await t.pump();
    expect(sdr.calls, contains('watch:5705'));
    await stopAll(t, c);
  });

  testWidgets('Space toggles the main source even after clicking a button', (t) async {
    final dji = FakeBackend();
    final c = await pump(t, dji);
    await t.tap(find.byKey(const ValueKey('card-toggle-dji')));
    await t.pump();
    expect(c.read(sessionProvider).running, isTrue);
    await t.sendKeyEvent(LogicalKeyboardKey.space);
    await t.pump();
    expect(c.read(sessionProvider).running, isFalse, reason: 'Space stops');
    await t.sendKeyEvent(LogicalKeyboardKey.space);
    await t.pump();
    expect(c.read(sessionProvider).running, isTrue, reason: 'Space starts again');
    await stopAll(t, c);
  });

  testWidgets('keyboard: D diagnostics, C channels, 3 PiP, Esc closes', (t) async {
    final c = await pump(t, FakeBackend(), sdr: FakeSdr()..next = sdrLive());
    await t.sendKeyEvent(LogicalKeyboardKey.keyD);
    expect(c.read(settingsProvider).showDiagnostics, isTrue);
    await t.sendKeyEvent(LogicalKeyboardKey.keyC);
    await t.pump();
    expect(c.read(panelProvider), Panel.channels);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pump();
    expect(c.read(panelProvider), Panel.none);
    await t.sendKeyEvent(LogicalKeyboardKey.digit3);
    expect(c.read(settingsProvider).layout, LayoutMode.pip, reason: 'layouts work with nothing running');
    await t.pump(const Duration(seconds: 4));
  });

  testWidgets('Esc in Tune goes back to Channels', (t) async {
    final c = await pump(t, FakeBackend(), sdr: FakeSdr()..next = sdrLive());
    c.read(sdrProvider.notifier).start();
    await settle(t, c);
    await openPanel(t, c, Panel.tune);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pump();
    expect(c.read(panelProvider), Panel.channels);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pump();
    expect(c.read(panelProvider), Panel.none);
    await stopAll(t, c);
  });

  testWidgets('settings: diversity change is saved and applied', (t) async {
    final sdr = FakeSdr()..next = sdrLive();
    final c = await pump(t, FakeBackend(), sdr: sdr);
    c.read(sdrProvider.notifier).start();
    await settle(t, c);
    await openPanel(t, c, Panel.settings);
    await t.tap(find.descendant(of: find.byKey(const ValueKey('settings-sheet')), matching: find.text('Analog')).last);
    await t.pump(const Duration(seconds: 1));
    await t.tap(find.text('Best'));
    await t.pump(const Duration(seconds: 1));
    expect(c.read(settingsProvider).sdr.diversity, Diversity.best);
    expect(sdr.calls, contains('configure:best'));
    await stopAll(t, c);
  });

  testWidgets('each tile diagnostics button opens only its own panel', (t) async {
    final dji = FakeBackend();
    final sdr = FakeSdr()..next = sdrLive();
    final c = await pump(t, dji, sdr: sdr);
    c.read(sessionProvider.notifier).start();
    c.read(sdrProvider.notifier).start();
    await settle(t, c);
    c.read(settingsProvider.notifier).toggleDiagnosticsFor(Source.sdr);
    await t.pump(const Duration(seconds: 1));
    expect(find.byKey(const ValueKey('diagnostics-sdr')), findsOneWidget);
    expect(find.byKey(const ValueKey('diagnostics-dji')), findsNothing);
    // toolbar / D: all on, then all off
    await t.sendKeyEvent(LogicalKeyboardKey.keyD);
    await t.pump(const Duration(seconds: 1));
    expect(find.byKey(const ValueKey('diagnostics-sdr')), findsNothing, reason: 'D closes all when any is open');
    await t.sendKeyEvent(LogicalKeyboardKey.keyD);
    await t.pump(const Duration(seconds: 1));
    expect(find.byKey(const ValueKey('diagnostics-dji')), findsOneWidget);
    expect(find.byKey(const ValueKey('diagnostics-sdr')), findsOneWidget);
    await stopAll(t, c);
  });

  testWidgets('swap exchanges sides in side by side; show large switches to Single', (t) async {
    final dji = FakeBackend()..next = const SessionStatus(state: SessionState.playing, width: 1920, height: 1080);
    final sdr = FakeSdr()..next = sdrLive();
    final c = await pump(t, dji, sdr: sdr);
    c.read(sessionProvider.notifier).start();
    c.read(sdrProvider.notifier).start();
    await settle(t, c);
    double leftOf(String k) => t.getTopLeft(find.byKey(ValueKey(k))).dx;
    expect(leftOf('tile-dji'), lessThan(leftOf('tile-sdr')));
    await t.sendKeyEvent(LogicalKeyboardKey.keyX);
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(leftOf('tile-sdr'), lessThan(leftOf('tile-dji')), reason: 'X swaps sides');
    // the expand button on the DJI tile: DJI large, Single layout
    final n = c.read(settingsProvider.notifier);
    await n.setMainSource(Source.dji);
    await n.setLayout(LayoutMode.single);
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.byKey(const ValueKey('mini-sdr')), findsNothing, reason: 'Single shows the main feed only');
    await stopAll(t, c);
  });

  testWidgets('settings hold no duplicate or developer-only options', (t) async {
    final c = await pump(t, FakeBackend());
    await openPanel(t, c, Panel.settings);
    expect(find.text('Default layout with two sources'), findsNothing, reason: 'the toolbar switcher sets the layout');
    Future<void> page(String name) async {
      await t.tap(find.descendant(of: find.byKey(const ValueKey('settings-sheet')), matching: find.text(name)).last);
      await t.pump(const Duration(seconds: 1));
    }

    await page('DJI · Cosmostreamer');
    expect(find.text('Hardware decoding'), findsNothing, reason: 'always on; the core falls back by itself');
    expect(find.byKey(const ValueKey('port-field')), findsOneWidget);
    await page('Analog');
    expect(find.text('Analog receiver'), findsOneWidget);
    expect(find.text('Colour filter'), findsOneWidget);
    expect(find.text('Diversity'), findsOneWidget);
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('About credits upstream projects and discloses AI assistance', (t) async {
    final c = await pump(t, FakeBackend());
    await openPanel(t, c, Panel.settings);
    await t.tap(find.text('About'));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.textContaining('Kepyur by Gilang'), findsOneWidget);
    expect(find.textContaining('Cosmostreamer on your Raspberry Pi'), findsOneWidget);
    expect(find.textContaining('AI assistance'), findsOneWidget);
    expect(find.textContaining('Never use it as the pilot'), findsOneWidget);
  });

  testWidgets('Tab cycles the layout and never focuses a control, so Space only toggles the source', (t) async {
    final sdr = FakeSdr()..next = sdrLive();
    final c = await pump(t, FakeBackend(), sdr: sdr);
    c.read(sdrProvider.notifier).start();
    await settle(t, c);
    await c.read(settingsProvider.notifier).setMainSource(Source.sdr);
    await c.read(settingsProvider.notifier).setLayout(LayoutMode.single);
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    expect(c.read(settingsProvider).layout, LayoutMode.sideBySide);
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    expect(c.read(settingsProvider).layout, LayoutMode.pip);
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    expect(c.read(settingsProvider).layout, LayoutMode.single, reason: 'wraps around');
    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(c.read(settingsProvider).layout, LayoutMode.pip, reason: 'Shift+Tab goes back');
    await openPanel(t, c, Panel.tune);
    for (var i = 0; i < 6; i++) {
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
    }
    await t.pump();
    final focused = FocusManager.instance.primaryFocus?.context?.widget;
    expect(focused, isNot(isA<InkWell>()), reason: 'focused: $focused');
    final before = List.of(sdr.calls);
    await t.sendKeyEvent(LogicalKeyboardKey.space);
    await t.pump();
    expect(c.read(sdrProvider).running, isFalse, reason: 'Space stopped the main source');
    expect(sdr.calls.skip(before.length).where((x) => x.startsWith('watch')), isEmpty, reason: 'no tune cell pressed');
    await t.pump(const Duration(seconds: 4));
  });

  testWidgets('holding Tab cycles the layout once and never focuses a control', (t) async {
    final sdr = FakeSdr()..next = sdrLive();
    final c = await pump(t, FakeBackend(), sdr: sdr);
    c.read(sdrProvider.notifier).start();
    await settle(t, c);
    await openPanel(t, c, Panel.tune);
    await t.sendKeyDownEvent(LogicalKeyboardKey.tab);
    for (var i = 0; i < 6; i++) {
      await t.sendKeyRepeatEvent(LogicalKeyboardKey.tab);
    }
    await t.sendKeyUpEvent(LogicalKeyboardKey.tab);
    await t.pump();
    expect(c.read(settingsProvider).layout, LayoutMode.pip, reason: 'side by side -> PiP, once');
    final focused = FocusManager.instance.primaryFocus?.context?.widget;
    expect(focused, isNot(isA<InkWell>()), reason: 'focused: $focused');
    c.read(sdrProvider.notifier).stop();
    await t.pump(const Duration(seconds: 4));
  });

  testWidgets('Tab in a text field moves between fields, not the layout', (t) async {
    final c = await pump(t, FakeBackend());
    await openPanel(t, c, Panel.settings);
    await t.tap(
      find
          .descendant(of: find.byKey(const ValueKey('settings-sheet')), matching: find.text('DJI · Cosmostreamer'))
          .last,
    );
    await t.pump(const Duration(seconds: 1));
    await t.tap(find.byKey(const ValueKey('port-field')));
    await t.pump();
    final before = c.read(settingsProvider).layout;
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pump();
    expect(c.read(settingsProvider).layout, before);
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('fullscreen drops the window title and its window-controls space', (t) async {
    await pump(t, FakeBackend());
    Future<void> send(bool fs) async {
      await t.binding.defaultBinaryMessenger.handlePlatformMessage(
        'fpv_spectator/video',
        const StandardMethodCodec().encodeMethodCall(MethodCall('fullScreenChanged', fs)),
        (_) {},
      );
      await t.pump();
    }

    final title = find.byKey(const ValueKey('window-title'));
    expect(title, findsOneWidget);
    final windowedX = t.getTopLeft(find.byKey(const ValueKey('layout-switcher'))).dx;
    await send(true);
    expect(title, findsNothing, reason: 'no title in fullscreen');
    await send(false);
    expect(title, findsOneWidget, reason: 'title back when windowed');
    expect(t.getTopLeft(find.byKey(const ValueKey('layout-switcher'))).dx, windowedX);
    await t.pump(const Duration(seconds: 1));
  });
}
