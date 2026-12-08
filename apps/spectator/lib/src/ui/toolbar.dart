// SPDX-License-Identifier: GPL-2.0-or-later
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/sdr_session.dart';
import '../state/session.dart';
import '../state/settings.dart';
import '../state/tiles.dart';
import '../state/ui_state.dart';
import '../state/video.dart';
import 'theme.dart';
import 'widgets.dart';

/// Unified title bar: window controls area, app name, layout switcher,
/// Sources (one status dot per source), diagnostics, settings, fullscreen.
/// Dragging empty space moves the window.
class AppToolbar extends ConsumerWidget {
  const AppToolbar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider);
    // Coarse state only: the toolbar must not rebuild on every status poll.
    final djiState = ref.watch(tileProvider(Source.dji).select((v) => v.state));
    final sdrState = ref.watch(tileProvider(Source.sdr).select((v) => v.state));
    // A failed start leaves the tile in an error state but the source is not
    // running: only real sessions count.
    final both = ref.watch(sessionProvider.select((v) => v.running)) && ref.watch(sdrProvider.select((v) => v.running));
    final video = ref.read(videoChannelProvider);
    final panel = ref.watch(panelProvider);

    // Window drag / double-click zoom only on empty areas (title, gaps), so
    // control clicks are never delayed by a double-tap recognizer or lost to
    // a small drag.
    Widget dragArea(Widget child) => GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanStart: (_) => video.startWindowDrag(),
      onDoubleTap: () => video.zoomWindow(),
      child: child,
    );

    // macOS convention: the app name follows the window controls. In
    // fullscreen those are hidden, so drop their space and the name (the
    // video is the point there).
    final fullScreen = ref.watch(fullScreenProvider);
    return Container(
      height: 52,
      padding: EdgeInsets.only(left: fullScreen ? 20 : 76, right: 12),
      decoration: const BoxDecoration(
        color: Color(0xEB121417),
        border: Border(bottom: BorderSide(color: C.border)),
      ),
      child: Row(
        children: [
          if (!fullScreen)
            dragArea(
              const Align(
                alignment: Alignment.centerLeft,
                child: Text('Nobair', key: ValueKey('window-title'), style: T.window),
              ),
            ),
          Expanded(child: dragArea(const SizedBox.expand())),
          Opacity(
            opacity: both ? 1 : 0.4,
            child: IgnorePointer(
              ignoring: !both,
              child: Segmented<LayoutMode>(
                key: const ValueKey('layout-switcher'),
                options: const {
                  LayoutMode.single: 'Single',
                  LayoutMode.sideBySide: 'Side by side',
                  LayoutMode.pip: 'PiP',
                },
                icons: const {
                  LayoutMode.single: Icons.crop_square,
                  LayoutMode.sideBySide: Icons.vertical_split_outlined,
                  LayoutMode.pip: Icons.picture_in_picture_alt_outlined,
                },
                selected: s.layout,
                onSelect: (m) => ref.read(settingsProvider.notifier).setLayout(m),
              ),
            ),
          ),
          Expanded(child: dragArea(const SizedBox.expand())),
          ExcludeFocus(
            child: Material(
              color: panel == Panel.sources ? C.borderStrong : C.raised,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
                side: const BorderSide(color: C.borderStrong),
              ),
              child: InkWell(
                // Not focusable: Space is the global start/stop shortcut and must not
                // also press a focused control.
                canRequestFocus: false,
                key: const ValueKey('sources-button'),
                borderRadius: BorderRadius.circular(8),
                onTap: () => ref.read(panelProvider.notifier).toggle(Panel.sources),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                  child: Row(
                    children: [
                      const Icon(Icons.tune, size: 16, color: C.text),
                      const SizedBox(width: 8),
                      const Text('Sources', style: T.label),
                      const SizedBox(width: 10),
                      _Dot(state: djiState),
                      const SizedBox(width: 5),
                      Text('DJI', style: T.caption),
                      const SizedBox(width: 10),
                      _Dot(state: sdrState),
                      const SizedBox(width: 5),
                      Text('Analog', style: T.caption),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          AppIconButton(
            icon: Icons.monitor_heart_outlined,
            tooltip: 'Diagnostics (D)',
            style: s.showDiagnostics ? IconButtonStyle.active : IconButtonStyle.ghost,
            onPressed: () => ref.read(settingsProvider.notifier).toggleDiagnostics(),
          ),
          AppIconButton(
            icon: Icons.settings_outlined,
            tooltip: 'Settings (⌘,)',
            onPressed: () => ref.read(panelProvider.notifier).toggle(Panel.settings),
          ),
          AppIconButton(icon: Icons.fullscreen, tooltip: 'Fullscreen (F)', onPressed: () => video.toggleFullScreen()),
        ],
      ),
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot({required this.state});
  final TileState state;
  @override
  Widget build(BuildContext context) => Container(
    width: 8,
    height: 8,
    decoration: BoxDecoration(color: stateColor(state), shape: BoxShape.circle),
  );
}
