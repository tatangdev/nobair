// SPDX-License-Identifier: GPL-2.0-or-later
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../sdr/channel_step.dart';
import '../sdr/channels.dart';
import '../sdr/sdr_models.dart';
import '../state/sdr_session.dart';
import '../state/ui_state.dart';
import 'theme.dart';
import 'widgets.dart';

/// What the bar shows; compared by value so the 4 Hz status polls rebuild it only when this changes.
class _QuickView {
  const _QuickView({required this.ready, required this.scanning, this.watch, this.pilots = const []});
  final bool ready;
  final bool scanning;
  final WatchInfo? watch;
  final List<Pilot> pilots;

  static _QuickView of(SdrView v) {
    final r = v.status.radio;
    return _QuickView(
      ready: v.running && v.status.phase == SdrPhase.ready,
      scanning: r?.scanning ?? false,
      watch: r?.watch,
      pilots: r?.pilots ?? const [],
    );
  }

  String? get _key => watch == null ? null : '${watch!.system.name}:${watch!.mhz}';

  @override
  bool operator ==(Object other) =>
      other is _QuickView &&
      other.ready == ready &&
      other.scanning == scanning &&
      other._key == _key &&
      listEquals(other.pilots, pilots);
  @override
  int get hashCode => Object.hash(ready, scanning, _key, Object.hashAll(pilots));
}

/// Quick controls on the analog / HDZero tile, also in fullscreen: scan, previous / next channel, and the
/// channel list. ‹ › step through what the last scan found, else through the current band.
class SdrQuickBar extends ConsumerWidget {
  const SdrQuickBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final v = ref.watch(sdrProvider.select(_QuickView.of));
    if (!v.ready) return const SizedBox.shrink();
    final ctl = ref.read(sdrProvider.notifier);
    void step(int dir) {
      final c = stepChannel(current: v.watch, pilots: v.pilots, dir: dir);
      if (c != null) ctl.watch(c);
    }

    final canStep = !v.scanning && stepChannel(current: v.watch, pilots: v.pilots, dir: 1) != null;
    final w = v.watch;
    final label = v.scanning ? 'Scanning…' : (w == null ? 'No channel' : channelLabel(w.mhz));
    final stepTip = v.pilots.isNotEmpty ? 'found channel' : 'channel in this band';
    return Container(
      key: const ValueKey('sdr-quick-bar'),
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: C.overlay,
        borderRadius: BorderRadius.circular(R.card),
        border: Border.all(color: C.borderStrong),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AppIconButton(
            key: const ValueKey('quick-scan'),
            icon: v.scanning ? Icons.stop_rounded : Icons.radar,
            tooltip: v.scanning ? 'Stop scan' : 'Scan',
            style: IconButtonStyle.overlay,
            onPressed: v.scanning ? ctl.stopScan : () => ctl.scan(ref.read(sdrProvider).scanScope),
          ),
          const SizedBox(width: 6),
          AppIconButton(
            key: const ValueKey('quick-prev'),
            icon: Icons.chevron_left,
            tooltip: 'Previous $stepTip',
            style: IconButtonStyle.overlay,
            onPressed: canStep ? () => step(-1) : null,
          ),
          GestureDetector(
            key: const ValueKey('quick-channel'),
            behavior: HitTestBehavior.opaque,
            onTap: () => ref.read(panelProvider.notifier).open(Panel.channels),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 128),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Text(
                  label,
                  textAlign: TextAlign.center,
                  style: T.monoStrong.copyWith(fontSize: 14),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ),
          AppIconButton(
            key: const ValueKey('quick-next'),
            icon: Icons.chevron_right,
            tooltip: 'Next $stepTip',
            style: IconButtonStyle.overlay,
            onPressed: canStep ? () => step(1) : null,
          ),
          const SizedBox(width: 6),
          AppIconButton(
            key: const ValueKey('quick-channels'),
            icon: Icons.list,
            tooltip: 'Channels (C)',
            style: IconButtonStyle.overlay,
            onPressed: () => ref.read(panelProvider.notifier).open(Panel.channels),
          ),
        ],
      ),
    );
  }
}
