// SPDX-License-Identifier: GPL-2.0-or-later
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/settings.dart';
import '../state/ui_state.dart';
import '../state/video.dart';
import 'theme.dart';
import 'widgets.dart';

/// Unified title bar: window controls area, app name, layout switcher,
/// Title, layout switcher (Single / Side by side / PiP), diagnostics, settings, fullscreen. Each source starts
/// and stops on its own card.
/// Dragging empty space moves the window.
class AppToolbar extends ConsumerWidget {
  const AppToolbar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider);
    final video = ref.read(videoChannelProvider);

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
          Segmented<LayoutMode>(
            key: const ValueKey('layout-switcher'),
            options: const {LayoutMode.single: 'Single', LayoutMode.sideBySide: 'Side by side', LayoutMode.pip: 'PiP'},
            icons: const {
              LayoutMode.single: Icons.crop_square,
              LayoutMode.sideBySide: Icons.vertical_split_outlined,
              LayoutMode.pip: Icons.picture_in_picture_alt_outlined,
            },
            selected: s.layout,
            onSelect: (m) => ref.read(settingsProvider.notifier).setLayout(m),
          ),
          Expanded(child: dragArea(const SizedBox.expand())),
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
