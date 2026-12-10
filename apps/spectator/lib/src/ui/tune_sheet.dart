// SPDX-License-Identifier: GPL-2.0-or-later
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../sdr/channels.dart';
import '../sdr/sdr_models.dart';
import '../state/sdr_session.dart';
import '../state/settings.dart';
import '../state/ui_state.dart';
import 'motion.dart';
import 'theme.dart';
import 'widgets.dart';

/// Full-window channel grid (the screen the design system is based on):
/// video system switch, recent channels, R/F/E/B/A × 1–8 with frequencies;
/// cells the selected system cannot use are dimmed. The other source keeps
/// playing underneath.
class TuneSheet extends ConsumerStatefulWidget {
  const TuneSheet({super.key});
  @override
  ConsumerState<TuneSheet> createState() => _TuneSheetState();
}

class _TuneSheetState extends ConsumerState<TuneSheet> {
  VideoSystem? _system;

  @override
  Widget build(BuildContext context) {
    // Only what the sheet shows, so status polls don't rebuild the grid.
    // Tuning needs a ready receiver (the sheet also closes when it stops).
    final ready = ref.watch(sdrProvider.select((v) => v.running && v.status.phase == SdrPhase.ready));
    final current = ref.watch(
      sdrProvider.select((v) {
        final w = v.status.radio?.watch;
        return w == null ? null : ChannelRef(w.mhz, w.system);
      }),
    );
    final s = ref.watch(settingsProvider);
    final system = _system ?? current?.system ?? s.lastChannel?.system ?? VideoSystem.analog;

    void tune(ChannelRef c, [FpvChannel? channel]) {
      ref.read(sdrProvider.notifier).watch(c, channel: channel);
      // On failure stay open and go back to Channels, which shows the error.
      final failed = ref.read(sdrProvider).error != null;
      ref.read(panelProvider.notifier).open(failed ? Panel.channels : Panel.none);
    }

    return Container(
      key: const ValueKey('tune-sheet'),
      color: C.surface,
      padding: const EdgeInsets.fromLTRB(32, 28, 32, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              InkWell(
                // Not focusable: Space is the global start/stop shortcut and must not
                // also press a focused control.
                canRequestFocus: false,
                onTap: () => ref.read(panelProvider.notifier).open(Panel.channels),
                child: Row(
                  children: [
                    const Icon(Icons.chevron_left, size: 20, color: C.text2),
                    Text('Channels', style: T.body.copyWith(color: C.text2)),
                  ],
                ),
              ),
              const SizedBox(width: 16),
              const Expanded(child: Text('Tune manually · Analog / HDZero receiver', style: T.section)),
              Text('Video system', style: T.label.copyWith(color: C.text2)),
              const SizedBox(width: 12),
              Segmented<VideoSystem>(
                key: const ValueKey('video-system'),
                options: const {VideoSystem.analog: 'Analog', VideoSystem.hdzero: 'HDZero'},
                selected: system,
                onSelect: (x) => setState(() => _system = x),
              ),
            ],
          ),
          const SizedBox(height: 20),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 240,
                  // scrolls when there are more recent channels than fit
                  child: ListView(
                    children: [
                      Text('Recent', style: T.label.copyWith(color: C.text2)),
                      const SizedBox(height: 10),
                      for (final r in s.recent)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: InkWell(
                            // Not focusable: Space is the global start/stop shortcut and must not
                            // also press a focused control.
                            canRequestFocus: false,
                            borderRadius: BorderRadius.circular(R.card),
                            onTap: ready ? () => tune(r) : null,
                            child: RaisedCard(
                              selected: r == current,
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(channelLabel(r.mhz), style: T.monoStrong.copyWith(fontSize: 15)),
                                  const SizedBox(height: 8),
                                  SystemBadge(label: systemLabel(r.system)),
                                ],
                              ),
                            ),
                          ),
                        ),
                      if (s.recent.isEmpty) Text('Channels you watch appear here.', style: T.caption),
                    ],
                  ),
                ),
                const SizedBox(width: 28),
                Expanded(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const SizedBox(width: 34),
                            for (var i = 1; i <= 8; i++)
                              Expanded(
                                child: Center(
                                  child: Text('$i', style: T.monoValue.copyWith(color: C.text2, fontSize: 13)),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        for (final (i, b) in bandOrder.indexed)
                          Rise(
                            delay: staggerFor(i),
                            dy: 10,
                            child: Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: Row(
                                children: [
                                  SizedBox(
                                    width: 34,
                                    child: Text(b, style: T.monoStrong.copyWith(color: C.text2, fontSize: 15)),
                                  ),
                                  for (final c in band(b))
                                    Expanded(
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(horizontal: 5),
                                        child: _Cell(
                                          channel: c,
                                          enabled: ready && c.supports(system),
                                          selected:
                                              current != null &&
                                              current.system == system &&
                                              (current.mhz - c.mhz).abs() < 0.5,
                                          onTap: () => tune(ChannelRef(c.mhz.toDouble(), system), c),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          Text(
            'Click a channel to tune. Esc or ‹ Channels goes back. The other source keeps playing.',
            style: T.caption.copyWith(color: C.text3),
          ),
        ],
      ),
    );
  }
}

class _Cell extends StatelessWidget {
  const _Cell({required this.channel, required this.enabled, required this.selected, required this.onTap});
  final FpvChannel channel;
  final bool enabled;
  final bool selected;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final fg = selected ? C.onAccent : (enabled ? C.text : C.text3);
    return Pressable(
      scale: PressScale.card,
      enabled: enabled,
      child: AnimatedOpacity(
        opacity: enabled ? 1 : 0.55,
        duration: md(context, Dur.colour),
        child: Material(
          color: selected ? C.accent : C.raised,
          animationDuration: md(context, Dur.colour),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: BorderSide(color: selected ? C.accent : C.border),
          ),
          child: InkWell(
            // Not focusable: Space is the global start/stop shortcut and must not
            // also press a focused control.
            canRequestFocus: false,
            key: ValueKey('cell-${channel.name}'),
            borderRadius: BorderRadius.circular(8),
            onTap: enabled ? onTap : null,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(channel.name, style: T.monoStrong.copyWith(color: fg)),
                  const SizedBox(height: 2),
                  Text('${channel.mhz} MHz', style: T.monoValue.copyWith(color: selected ? C.onAccent : C.text3)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
