// SPDX-License-Identifier: GPL-2.0-or-later
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/session.dart';
import 'format.dart';

/// Rebuilds at the status poll rate (4 Hz), never per video frame.
class DiagnosticsPanel extends ConsumerWidget {
  const DiagnosticsPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final v = ref.watch(sessionProvider);
    final s = v.status;
    final hw = switch (s.hardwareDecoding) {
      true => 'Yes (VideoToolbox GPU buffers)',
      false => 'No (software decode)',
      null => 'Unknown (no picture yet)',
    };
    final rows = <(String, String)>[
      ('State', v.state.name),
      ('Listening', s.listenAddress ?? '—'),
      ('Backend', s.backend ?? '—'),
      ('Codec', s.codec ?? '—'),
      ('Resolution', s.width == null ? '—' : '${s.width} × ${s.height}'),
      ('Hardware decode', hw),
      ('Bitrate', fmtBitrate(s.bitrateBps)),
      ('Received', '${fmtBytes(s.bytes)} in ${s.datagrams} datagrams'),
      ('Datagrams/s', fmtNum(s.datagramRate, digits: 0)),
      if (s.filteredDatagrams > 0) ('Filtered (other sender)', '${s.filteredDatagrams}'),
      ('Decoded fps', fmtNum(s.decodedFps)),
      ('Rendered fps', fmtNum(s.renderedFps)),
      ('Avg decode time', s.avgDecodeMs == null ? '—' : '${fmtNum(s.avgDecodeMs, digits: 2)} ms'),
      ('Decoded / rendered', '${s.decodedFrames} / ${s.renderedFrames}'),
      ('Stale frames skipped', '${s.droppedStaleFrames}'),
      ('Corrupt (concealed)', '${s.corruptFrames}'),
      ('Decode errors', '${s.decodeErrors}'),
      ('Parser errors', '${s.parserErrors}'),
      ('Queue', '${s.queueDepth} / ${s.queueCapacity} datagrams'),
      ('Queue overflow', '${s.queueOverflowDatagrams} datagrams'),
      ('Decoder resets', '${s.decoderResets}'),
      ('Since last data', fmtMs(s.msSinceDatagram)),
      ('Since last picture', fmtMs(s.msSinceFrame)),
      ('Packet loss', 'not measurable (raw UDP has no sequence numbers)'),
      ('End-to-end latency', 'not measured in-app (needs a physical reference)'),
    ];
    return Container(
      key: const ValueKey('diagnostics-panel'),
      width: 340,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xE0101010),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white12),
      ),
      child: DefaultTextStyle(
        style: const TextStyle(
          color: Colors.white,
          fontSize: 12,
          fontFeatures: [FontFeature.tabularFigures()],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Diagnostics', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
            const SizedBox(height: 8),
            for (final (k, val) in rows)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 1.5),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 130,
                      child: Text(k, style: const TextStyle(color: Colors.white60)),
                    ),
                    Expanded(child: Text(val)),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
