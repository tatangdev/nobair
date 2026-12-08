// SPDX-License-Identifier: GPL-2.0-or-later
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/sdr_session.dart';
import '../state/session.dart';
import '../state/settings.dart';
import 'motion.dart';
import 'theme.dart';
import 'widgets.dart';

/// Shown when no source is running.
class FirstRun extends ConsumerWidget {
  const FirstRun({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Only the start errors: this screen stays mounted (faded out) while
    // sources run, so it must not rebuild on status polls.
    final djiError = ref.watch(sessionProvider.select((v) => v.error));
    final sdrError = ref.watch(sdrProvider.select((v) => v.error));
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('Watch FPV together', key: ValueKey('first-run-title'), style: T.overlay),
          const SizedBox(height: 12),
          Text(
            'Connect a source. You can run one DJI and one analog / HDZero feed side by side.',
            style: T.body.copyWith(color: C.text2),
          ),
          const SizedBox(height: 24),
          Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Rise(
                child: _Option(
                  source: Source.dji,
                  badge: 'DJI · Cosmostreamer',
                  title: 'DJI digital',
                  body:
                      'Goggles 2 → USB → Raspberry Pi running Cosmostreamer → Ethernet. Raw UDP H.264, default port 3000.',
                  button: 'Start DJI',
                  primary: true,
                  error: djiError,
                  onStart: () => ref.read(sessionProvider.notifier).start(),
                ),
              ),
              const SizedBox(width: 20),
              Rise(
                delay: staggerFor(1),
                child: _Option(
                  source: Source.sdr,
                  badge: 'Analog / HDZero',
                  title: 'Analog & HDZero 5.8 GHz',
                  body:
                      'USB Wi-Fi adapter used as a receiver (TP-Link Archer T4U v3, T3U, T3U Plus). Scans for every pilot in the air.',
                  button: 'Start analog',
                  primary: false,
                  error: sdrError,
                  onStart: () => ref.read(sdrProvider.notifier).start(),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Option extends StatelessWidget {
  const _Option({
    required this.source,
    required this.badge,
    required this.title,
    required this.body,
    required this.button,
    required this.primary,
    required this.onStart,
    this.error,
  });
  final Source source;
  final String badge, title, body, button;
  final bool primary;
  final VoidCallback onStart;
  final String? error;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 340,
    child: Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: C.surface,
        borderRadius: BorderRadius.circular(R.card),
        border: Border.all(color: C.borderStrong),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SourceBadge(source: source, label: badge),
          const SizedBox(height: 12),
          Text(title, style: T.section),
          const SizedBox(height: 12),
          Text(body, style: T.body.copyWith(color: C.text2)),
          const SizedBox(height: 12),
          AppButton(
            key: ValueKey('start-${source.name}'),
            label: button,
            icon: source == Source.dji ? Icons.play_arrow_rounded : Icons.settings_input_antenna,
            kind: primary ? ButtonKind.primary : ButtonKind.secondary,
            onPressed: onStart,
          ),
          if (error != null) ...[const SizedBox(height: 10), Text(error!, style: T.caption.copyWith(color: C.error))],
        ],
      ),
    ),
  );
}
