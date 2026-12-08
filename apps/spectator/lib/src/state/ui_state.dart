// SPDX-License-Identifier: GPL-2.0-or-later
import 'package:flutter_riverpod/flutter_riverpod.dart';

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
