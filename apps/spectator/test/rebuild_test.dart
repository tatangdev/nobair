// SPDX-License-Identifier: GPL-2.0-or-later
// Status polls run 4 times a second per source and, on macOS, Dart shares
// the main thread with the video frame notifications. A poll that changes
// nothing visible must not rebuild the page, the tiles or open panels.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpv_spectator/src/receiver/models.dart';
import 'package:fpv_spectator/src/state/sdr_session.dart';
import 'package:fpv_spectator/src/state/session.dart';
import 'package:fpv_spectator/src/state/ui_state.dart';
import 'package:fpv_spectator/src/ui/channels_panel.dart';
import 'package:fpv_spectator/src/ui/home_page.dart';
import 'package:fpv_spectator/src/ui/theme.dart';
import 'package:fpv_spectator/src/ui/toolbar.dart';
import 'package:fpv_spectator/src/ui/video_tile.dart';

import 'fakes.dart';

void main() {
  testWidgets('steady polls with both sources live rebuild nothing', (t) async {
    final dji = FakeBackend()
      ..next = const SessionStatus(state: SessionState.playing, width: 1920, height: 1080, decodedFps: 60);
    final sdr = FakeSdr()..next = sdrLive();
    final overrides = await testOverrides(dji, sdr: sdr);
    await t.binding.setSurfaceSize(const Size(1440, 900));
    await t.pumpWidget(
      ProviderScope(
        overrides: overrides,
        child: MaterialApp(theme: buildTheme(), home: const HomePage()),
      ),
    );
    await t.pump();
    final c = ProviderScope.containerOf(t.element(find.byType(HomePage)));
    c.read(sessionProvider.notifier).start();
    c.read(sdrProvider.notifier).start();
    c.read(panelProvider.notifier).open(Panel.channels);
    await t.pump();
    await t.pump(const Duration(seconds: 2));
    await t.pump(const Duration(seconds: 2)); // entrances started on the last frame finish

    final rebuilt = <Type>[];
    final prev = debugOnRebuildDirtyWidget;
    debugOnRebuildDirtyWidget = (e, _) => rebuilt.add(e.widget.runtimeType);
    for (var i = 0; i < 4; i++) {
      c.read(sessionProvider.notifier).refresh();
      c.read(sdrProvider.notifier).refresh();
      await t.pump();
    }
    debugOnRebuildDirtyWidget = prev;

    for (final type in [HomePage, AppToolbar, VideoTile, ChannelsPanel]) {
      expect(rebuilt.where((x) => x == type), isEmpty, reason: '$type rebuilt on a steady poll');
    }
    expect(rebuilt.length, lessThan(10), reason: 'rebuilt: $rebuilt');

    // A visible change still reaches the tile.
    dji.next = const SessionStatus(state: SessionState.playing, width: 1920, height: 1080, decodedFps: 30);
    c.read(sessionProvider.notifier).refresh();
    await t.pump();
    expect(find.textContaining('30 fps'), findsWidgets);

    c.read(sessionProvider.notifier).stop();
    c.read(sdrProvider.notifier).stop();
    await t.pump(const Duration(seconds: 4));
  });
}
