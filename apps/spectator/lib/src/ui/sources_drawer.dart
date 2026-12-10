// SPDX-License-Identifier: GPL-2.0-or-later
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../sdr/channels.dart';
import '../sdr/sdr_models.dart';
import '../state/sdr_session.dart';
import '../state/session.dart';
import '../state/settings.dart';
import '../state/tiles.dart';
import '../state/ui_state.dart';
import 'format.dart';
import 'motion.dart';
import 'theme.dart';
import 'widgets.dart';

/// Right drawer with one card per source; each starts and stops on its own.
/// Never changes system network settings.
class SourcesDrawer extends ConsumerWidget {
  const SourcesDrawer({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Container(
      key: const ValueKey('sources-drawer'),
      width: 420,
      decoration: const BoxDecoration(
        color: C.surface,
        border: Border(left: BorderSide(color: C.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PanelHeader(
            title: 'Sources',
            subtitle: 'Up to 1 DJI and 1 analog / HDZero feed at the same time',
            actions: [
              AppIconButton(
                icon: Icons.close,
                tooltip: 'Close (Esc)',
                onPressed: () => ref.read(panelProvider.notifier).close(),
              ),
            ],
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
              children: [
                const Rise(dy: 10, child: _DjiCard()),
                const SizedBox(height: 12),
                Rise(dy: 10, delay: staggerFor(1), child: const _SdrCard()),
                const SizedBox(height: 16),
                Text(
                  'Settings are saved on this Mac. Nobair never changes your network, firewall or Pi.',
                  style: T.caption.copyWith(color: C.text3),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CardHeader extends StatelessWidget {
  const _CardHeader({
    required this.source,
    required this.badge,
    required this.view,
    required this.running,
    required this.onToggle,
  });
  final Source source;
  final String badge;
  final TileView view;
  final bool running;
  final VoidCallback onToggle;
  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            SourceBadge(source: source, label: badge),
            StatusPill(state: view.state),
          ],
        ),
      ),
      AppButton(
        key: ValueKey('toggle-${source.name}'),
        label: running ? 'Stop' : 'Start',
        kind: running ? ButtonKind.danger : ButtonKind.primary,
        onPressed: onToggle,
      ),
    ],
  );
}

class _DjiCard extends ConsumerStatefulWidget {
  const _DjiCard();
  @override
  ConsumerState<_DjiCard> createState() => _DjiCardState();
}

class _DjiCardState extends ConsumerState<_DjiCard> {
  late final TextEditingController _port, _bind, _filter;
  String? _portError, _bindError, _filterError;
  bool _advanced = false;

  @override
  void initState() {
    super.initState();
    final r = ref.read(settingsProvider).receiver;
    _port = TextEditingController(text: '${r.port}');
    _bind = TextEditingController(text: r.bindAddress);
    _filter = TextEditingController(text: r.sourceFilter);
    _advanced = r.bindAddress.isNotEmpty || r.sourceFilter.isNotEmpty;
  }

  @override
  void dispose() {
    _port.dispose();
    _bind.dispose();
    _filter.dispose();
    super.dispose();
  }

  /// Save the fields as typed when they are all valid, without showing errors (those appear on Start or
  /// Enter). So a port typed and left with Esc, or started from the tile or Space, is the one used.
  void _saveIfValid(String _) {
    if (validatePort(_port.text) != null ||
        validateOptionalIp(_bind.text) != null ||
        validateOptionalIp(_filter.text) != null) {
      return;
    }
    final r = ref.read(settingsProvider).receiver;
    final next = r.copyWith(
      port: int.parse(_port.text.trim()),
      bindAddress: _bind.text.trim(),
      sourceFilter: _filter.text.trim(),
    );
    if (next.port != r.port || next.bindAddress != r.bindAddress || next.sourceFilter != r.sourceFilter) {
      ref.read(settingsProvider.notifier).setReceiver(next);
    }
  }

  bool _commit() {
    setState(() {
      _portError = validatePort(_port.text);
      _bindError = validateOptionalIp(_bind.text);
      _filterError = validateOptionalIp(_filter.text);
    });
    if (_portError != null || _bindError != null || _filterError != null) {
      return false;
    }
    final r = ref.read(settingsProvider).receiver;
    ref
        .read(settingsProvider.notifier)
        .setReceiver(
          r.copyWith(
            port: int.parse(_port.text.trim()),
            bindAddress: _bind.text.trim(),
            sourceFilter: _filter.text.trim(),
          ),
        );
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final v = ref.watch(sessionProvider);
    final s = ref.watch(settingsProvider);
    final tile = djiTile(v, keepLastFrame: s.keepLastFrame, port: s.receiver.port);
    final st = v.status;
    return RaisedCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _CardHeader(
            source: Source.dji,
            badge: 'DJI · Cosmostreamer',
            view: tile,
            running: v.running,
            onToggle: () {
              if (!v.running && !_commit()) return;
              ref.read(sessionProvider.notifier).toggle();
            },
          ),
          const SizedBox(height: 12),
          Shake(
            trigger: _portError,
            child: TextField(
              key: const ValueKey('port-field'),
              controller: _port,
              enabled: !v.running,
              style: T.monoValue.copyWith(fontSize: 14),
              inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(5)],
              decoration: InputDecoration(labelText: 'UDP port', errorText: _portError),
              onChanged: _saveIfValid,
              onSubmitted: (_) => _commit(),
            ),
          ),
          const SizedBox(height: 8),
          InkWell(
            // Not focusable: Space is the global start/stop shortcut and must not
            // also press a focused control.
            canRequestFocus: false,
            onTap: () => setState(() => _advanced = !_advanced),
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 8),
              decoration: const BoxDecoration(
                border: Border(top: BorderSide(color: C.border)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Advanced: listen on interface, accept only from…',
                      style: T.label.copyWith(color: C.text2),
                    ),
                  ),
                  Icon(_advanced ? Icons.expand_less : Icons.chevron_right, size: 18, color: C.text2),
                ],
              ),
            ),
          ),
          if (_advanced) ...[
            TextField(
              controller: _bind,
              enabled: !v.running,
              onChanged: _saveIfValid,
              style: T.monoValue.copyWith(fontSize: 14),
              decoration: InputDecoration(
                labelText: 'Listen on local address',
                helperText: 'Empty = all interfaces',
                errorText: _bindError,
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _filter,
              enabled: !v.running,
              onChanged: _saveIfValid,
              style: T.monoValue.copyWith(fontSize: 14),
              decoration: InputDecoration(
                labelText: 'Only accept video from',
                helperText: 'Empty = any sender',
                errorText: _filterError,
              ),
            ),
            const SizedBox(height: 8),
          ],
          if (v.running && st.datagrams > 0)
            Text(
              'Receiving ${fmtBitrate(st.bitrateBps)} · ${st.width ?? '?'}×${st.height ?? '?'} · '
              '${st.hardwareDecoding == true
                  ? 'HW decode'
                  : st.hardwareDecoding == false
                  ? 'SW decode'
                  : '—'}',
              style: T.monoValue.copyWith(color: C.text2),
            ),
          if (v.error != null && tile.state == TileState.error)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(v.error!, style: T.caption.copyWith(color: C.error)),
            ),
        ],
      ),
    );
  }
}

class _SdrCard extends ConsumerWidget {
  const _SdrCard();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final v = ref.watch(sdrProvider);
    final s = ref.watch(settingsProvider);
    final tile = sdrTile(v, keepLastFrame: s.keepLastFrame, showReadout: false);
    final r = v.status.radio;
    final w = r?.watch;
    final current = w != null ? ChannelRef(w.mhz, w.system) : s.lastChannel;
    final ready = v.running && v.status.phase == SdrPhase.ready;
    return RaisedCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _CardHeader(
            source: Source.sdr,
            badge: 'Analog / HDZero',
            view: tile,
            running: v.running,
            onToggle: () => ref.read(sdrProvider.notifier).toggle(),
          ),
          const SizedBox(height: 12),
          Text('Receiver', style: T.label.copyWith(color: C.text2)),
          const SizedBox(height: 6),
          Text(
            !v.running
                ? 'USB Wi-Fi adapter (TP-Link Archer T4U v3, T3U, T3U Plus)'
                : v.status.phase == SdrPhase.opening
                ? 'Opening adapter…'
                : r == null
                ? (v.status.error ?? '—')
                : '${r.chip.isEmpty ? 'RTL8812BU' : r.chip} · ${r.usb3 ? 'USB 3' : 'USB 2'}${r.usbUnstable ? ' · unstable' : ''}',
            style: T.monoValue.copyWith(color: C.text),
          ),
          if (current != null) ...[
            const SizedBox(height: 12),
            _ChannelLine(
              channel: current,
              bars: w?.bars ?? 0,
              status: w == null ? 'Last used' : (w.locked ? 'Watching' : 'Tuned'),
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: AppButton(
                  label: 'Scan',
                  icon: Icons.search,
                  kind: ButtonKind.primary,
                  expand: true,
                  onPressed: ready
                      ? () {
                          ref.read(sdrProvider.notifier).scan(ScanScope.all);
                          ref.read(panelProvider.notifier).open(Panel.channels);
                        }
                      : null,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: AppButton(
                  label: 'Tune manually',
                  icon: Icons.grid_view,
                  expand: true,
                  onPressed: ready ? () => ref.read(panelProvider.notifier).open(Panel.tune) : null,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            'Scan finds analog (NTSC/PAL) and HDZero on all 5.8 GHz bands. Recent channels are remembered.',
            style: T.caption.copyWith(color: C.text3),
          ),
          if (v.error != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(v.error!, style: T.caption.copyWith(color: C.error)),
            ),
        ],
      ),
    );
  }
}

class _ChannelLine extends StatelessWidget {
  const _ChannelLine({required this.channel, required this.bars, required this.status});
  final ChannelRef channel;
  final int bars;
  final String status;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
    decoration: BoxDecoration(
      color: C.canvas,
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: C.border),
    ),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(channelLabel(channel.mhz), style: T.monoStrong),
              const SizedBox(height: 4),
              Row(
                children: [
                  SystemBadge(label: systemLabel(channel.system)),
                  const SizedBox(width: 8),
                  Text(status, style: T.caption),
                ],
              ),
            ],
          ),
        ),
        SignalBars(level: bars),
      ],
    ),
  );
}
