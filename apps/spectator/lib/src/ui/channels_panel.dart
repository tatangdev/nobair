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

/// Kepyur-style channel list for the analog / HDZero receiver: one scan for
/// both systems, live progress, found pilots with system and signal, the
/// last used channel pinned on top, and a way to tune manually.
class ChannelsPanel extends ConsumerWidget {
  const ChannelsPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final v = ref.watch(sdrProvider);
    final s = ref.watch(settingsProvider);
    final ctl = ref.read(sdrProvider.notifier);
    final r = v.status.radio;
    final ready = v.running && v.status.phase == SdrPhase.ready;
    final pilots = r?.pilots ?? const <Pilot>[];
    final watching = r?.watch;
    final last = s.lastChannel;

    void pick(ChannelRef c) {
      ctl.watch(c);
      ref.read(panelProvider.notifier).close();
    }

    return Container(
      key: const ValueKey('channels-panel'),
      width: 412,
      decoration: const BoxDecoration(
        color: C.surface,
        border: Border(left: BorderSide(color: C.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PanelHeader(
            title: 'Channels',
            detail: r == null ? null : '${pilots.length} found${r.scanning ? ' so far' : ''}',
            actions: [
              AppIconButton(
                icon: Icons.settings_outlined,
                tooltip: 'Receiver settings',
                onPressed: () => ref.read(panelProvider.notifier).open(Panel.settings),
              ),
              AppIconButton(
                icon: Icons.close,
                tooltip: 'Close (Esc)',
                onPressed: () => ref.read(panelProvider.notifier).close(),
              ),
            ],
          ),
          // command errors (scan / tune / settings) while the receiver runs
          if (v.running && v.error != null)
            Container(
              key: const ValueKey('channels-error'),
              margin: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: C.error.withValues(alpha: .1),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: C.error.withValues(alpha: .5)),
              ),
              child: Text(v.error!, style: T.caption.copyWith(color: C.error)),
            ),
          if (!ready)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    !v.running
                        ? 'The analog / HDZero receiver is not running.'
                        : v.status.phase == SdrPhase.opening
                        ? 'Opening the USB adapter…'
                        : v.status.error ?? 'Receiver not ready.',
                    style: T.body.copyWith(color: C.text2),
                  ),
                  if (!v.running) ...[
                    const SizedBox(height: 12),
                    AppButton(
                      label: 'Start receiver',
                      kind: ButtonKind.primary,
                      icon: Icons.play_arrow_rounded,
                      onPressed: ctl.start,
                    ),
                  ],
                ],
              ),
            )
          else ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Segmented<ScanScope>(
                  key: const ValueKey('scan-scope'),
                  options: {for (final x in ScanScope.values) x: x.label},
                  selected: v.scanScope,
                  onSelect: ctl.scan,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 16, 16),
              child: r != null && r.scanning
                  ? Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      'Scanning · ${v.scanScope.label}',
                                      style: T.mono.copyWith(fontWeight: FontWeight.w700),
                                    ),
                                  ),
                                  if (r.scanStep != null && r.scanSteps != null)
                                    Text('step ${r.scanStep! + 1} of ${r.scanSteps}', style: T.monoValue),
                                ],
                              ),
                              const SizedBox(height: 8),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(3),
                                child: LinearProgressIndicator(
                                  minHeight: 6,
                                  value: (r.scanStep != null && (r.scanSteps ?? 0) > 0)
                                      ? (r.scanStep! + 1) / r.scanSteps!
                                      : null,
                                  backgroundColor: C.borderStrong,
                                  color: C.accent,
                                ),
                              ),
                              const SizedBox(height: 8),
                              if (r.freqHz > 0)
                                Text(
                                  'listening on ${channelLabel(r.freqHz / 1e6)}',
                                  style: T.monoValue.copyWith(color: C.text2),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 14),
                        AppButton(label: 'Stop', onPressed: ctl.stopScan),
                      ],
                    )
                  : AppButton(
                      key: const ValueKey('scan-button'),
                      label: 'Scan ${v.scanScope.label.toLowerCase()}',
                      icon: Icons.search,
                      kind: ButtonKind.primary,
                      expand: true,
                      onPressed: () => ctl.scan(v.scanScope),
                    ),
            ),
          ],
          Expanded(
            child: SingleChildScrollView(
              child: GlideList(
                children: [
                  if (last != null)
                    _ChannelRow(
                      key: ValueKey('last-${last.system.name}-${last.mhz.round()}'),
                      ref: last,
                      label: channelLabel(last.mhz),
                      system: systemLabel(last.system),
                      bars: pilots.where((p) => p.ref == last).map((p) => p.bars).firstOrNull ?? 0,
                      status: watching != null && ChannelRef(watching.mhz, watching.system) == last ? 'Watching' : '',
                      lastUsed: true,
                      onTap: ready ? () => pick(last) : null,
                    ),
                  for (final (i, p) in pilots.indexed)
                    _ChannelRow(
                      // stable key: only new pilots animate in
                      key: ValueKey('pilot-${p.system.name}-${p.mhz.round()}'),
                      delay: staggerFor(i + 1),
                      ref: p.ref,
                      label: p.label,
                      system: p.systemLabel,
                      bars: p.bars,
                      status: watching != null && ChannelRef(watching.mhz, watching.system) == p.ref
                          ? 'Watching'
                          : p.bars <= 1
                          ? 'Weak'
                          : 'Live',
                      onTap: ready ? () => pick(p.ref) : null,
                    ),
                  if (pilots.isEmpty && ready && !(r?.scanning ?? false))
                    Padding(
                      padding: const EdgeInsets.all(20),
                      child: Text(
                        'Nothing found yet. Scan, or tune manually if you know the channel.',
                        style: T.body.copyWith(color: C.text2),
                      ),
                    ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: AppButton(
              key: const ValueKey('tune-manually'),
              label: 'Tune manually',
              icon: Icons.grid_view,
              expand: true,
              onPressed: ready ? () => ref.read(panelProvider.notifier).open(Panel.tune) : null,
            ),
          ),
        ],
      ),
    );
  }
}

class _ChannelRow extends StatelessWidget {
  const _ChannelRow({
    super.key,
    this.delay = Duration.zero,
    required this.ref,
    required this.label,
    required this.system,
    required this.bars,
    required this.status,
    required this.onTap,
    this.lastUsed = false,
  });
  final ChannelRef ref;
  final String label;
  final String system;
  final int bars;
  final String status;
  final VoidCallback? onTap;
  final bool lastUsed;
  final Duration delay;

  // Rises in (staggered), presses to .985; the hover highlight is the
  // list's single gliding pill, so the row paints no hover of its own.
  @override
  Widget build(BuildContext context) => Rise(
    delay: delay,
    child: Pressable(
      scale: PressScale.row,
      enabled: onTap != null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: lastUsed ? C.accentSubtle.withValues(alpha: .7) : null,
            border: const Border(bottom: BorderSide(color: C.border)),
          ),
          child: Row(
            children: [
              if (lastUsed) ...[const Icon(Icons.schedule, size: 18, color: C.accent), const SizedBox(width: 12)],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (lastUsed) Text('Last used', style: T.caption.copyWith(color: C.accent)),
                    Text(label, style: T.monoStrong),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        SystemBadge(label: system),
                        if (status.isNotEmpty) ...[const SizedBox(width: 8), Text(status, style: T.caption)],
                      ],
                    ),
                  ],
                ),
              ),
              SignalBars(level: bars),
            ],
          ),
        ),
      ),
    ),
  );
}
