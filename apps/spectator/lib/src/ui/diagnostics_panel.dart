// SPDX-License-Identifier: GPL-2.0-or-later
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../sdr/channels.dart';
import '../state/sdr_session.dart';
import '../state/session.dart';
import '../state/settings.dart';
import 'format.dart';
import 'theme.dart';

/// Per-tile diagnostics. Rebuilds at the status poll rate (4 Hz), never per
/// video frame. Only measured values; unavailable ones say so.
class DiagnosticsPanel extends ConsumerWidget {
  const DiagnosticsPanel({super.key, required this.source});
  final Source source;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rows = source == Source.dji ? _dji(ref) : _sdr(ref);
    return Container(
      key: ValueKey('diagnostics-${source.name}'),
      width: 300,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: C.surface.withValues(alpha: 0.9),
        borderRadius: BorderRadius.circular(R.card),
        border: Border.all(color: C.borderStrong),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (k, val) in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 1.5),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: Text(k, style: T.caption)),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(val, textAlign: TextAlign.right, style: T.monoValue),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  List<(String, String)> _dji(WidgetRef ref) {
    final s = ref.watch(sessionProvider).status;
    return [
      (
        'Decoder',
        s.hardwareDecoding == null
            ? '—'
            : s.hardwareDecoding!
            ? 'VideoToolbox (HW)'
            : 'software',
      ),
      ('Resolution', s.width == null ? '—' : '${s.width}×${s.height}'),
      (
        'Colour',
        switch (s.pixelFormat) {
          null => '—',
          'BGRA' => 'BGRA · stream matrix (test)',
          final f => '$f · BT.601 (Flutter)',
        },
      ),
      ('Bitrate', fmtBitrate(s.bitrateBps)),
      ('Datagrams/s', fmtNum(s.datagramRate, digits: 0)),
      ('Decoded', '${fmtNum(s.decodedFps)} fps'),
      ('Shown', '${fmtNum(s.renderedFps)} fps'),
      ('Stale skipped', '${s.droppedStaleFrames}'),
      ('Repeated', '${s.reshownFrames}'),
      ('Empty display frames', '${s.emptyDisplayFrames}'),
      ('Decode time', s.avgDecodeMs == null ? '—' : '${fmtNum(s.avgDecodeMs, digits: 2)} ms'),
      ('Decode errors', '${s.decodeErrors}'),
      ('Queue', '${s.queueDepth} / ${s.queueCapacity}'),
      ('Dropped late', '${s.lateDroppedDatagrams}'),
      ('Since last data', fmtMs(s.msSinceDatagram)),
      ('Listening', s.listenAddress ?? '—'),
      ('Packet loss', 'n/a (raw UDP)'),
    ];
  }

  List<(String, String)> _sdr(WidgetRef ref) {
    final v = ref.watch(sdrProvider).status;
    final r = v.radio;
    final w = r?.watch;
    return [
      (
        'Receiver',
        r == null ? v.phase.name : '${r.chip.isEmpty ? 'RTL8812BU' : r.chip} · ${r.usb3 ? 'USB 3' : 'USB 2'}',
      ),
      ('Mode', r?.mode ?? '—'),
      ('Channel', w == null ? '—' : channelLabel(w.mhz)),
      ('System', w == null ? '—' : (w.system.name == 'hdzero' ? 'HDZero' : (r?.std ?? 'Analog'))),
      ('Locked', w == null ? '—' : (w.locked ? 'yes' : 'no')),
      ('Signal', w == null ? '—' : '${w.bars}/4'),
      if ((r?.antSnrDb ?? const []).isNotEmpty)
        ('Antenna SNR', r!.antSnrDb.map((e) => '${e.toStringAsFixed(0)} dB').join(' / ')),
      ('Decoded (radio)', w == null ? '—' : '${w.fps.toStringAsFixed(2)} fps'),
      ('Delivered', '${fmtNum(v.fps)} fps'),
      ('Shown', '${fmtNum(v.renderedFps)} fps'),
      ('Radio latency', w?.latencyMs == null ? '—' : '${w!.latencyMs!.toStringAsFixed(1)} ms'),
      ('Dropped', '${w?.dropped ?? r?.dropped ?? 0}'),
      ('USB', w?.usb ?? (r?.usbUnstable == true ? 'unstable' : 'ok')),
      ('Since last frame', fmtMs(v.msSinceFrame)),
      ('End-to-end', 'not measured'),
    ];
  }
}
