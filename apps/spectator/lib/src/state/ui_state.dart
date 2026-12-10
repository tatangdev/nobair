// SPDX-License-Identifier: GPL-2.0-or-later
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'settings.dart' show Source;

/// Which overlay is open. One at a time; Esc closes it.
enum Panel { none, sources, channels, tune, settings }

class PanelNotifier extends Notifier<Panel> {
  @override
  Panel build() => Panel.none;
  void open(Panel p) => state = p;
  void toggle(Panel p) => state = state == p ? Panel.none : p;
  void close() => state = Panel.none;
}

final panelProvider = NotifierProvider<PanelNotifier, Panel>(PanelNotifier.new);

/// The feed shown alone, edge to edge, with no app chrome (F or a double-click, like a video player's
/// fullscreen); null: the normal layout.
class FocusNotifier extends Notifier<Source?> {
  @override
  Source? build() => null;
  void focus(Source s) => state = s;
  void clear() => state = null;
}

final focusProvider = NotifierProvider<FocusNotifier, Source?>(FocusNotifier.new);
