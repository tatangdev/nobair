// SPDX-License-Identifier: GPL-2.0-or-later
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../receiver/models.dart';
import '../state/session.dart';
import '../state/settings.dart';
import '../state/video.dart';
import 'settings_dialog.dart';
import 'status_text.dart';

class ControlBar extends ConsumerStatefulWidget {
  const ControlBar({super.key});

  @override
  ConsumerState<ControlBar> createState() => _ControlBarState();
}

class _ControlBarState extends ConsumerState<ControlBar> {
  late final TextEditingController _port;
  String? _portError;

  @override
  void initState() {
    super.initState();
    _port = TextEditingController(text: '${ref.read(settingsProvider).receiver.port}');
  }

  @override
  void dispose() {
    _port.dispose();
    super.dispose();
  }

  bool _commitPort() {
    final err = validatePort(_port.text);
    setState(() => _portError = err);
    if (err != null) return false;
    final n = ref.read(settingsProvider.notifier);
    final r = ref.read(settingsProvider).receiver;
    final port = int.parse(_port.text.trim());
    if (port != r.port) n.setReceiver(r.copyWith(port: port));
    return true;
  }

  void _toggle() {
    final running = ref.read(sessionProvider).running;
    if (!running && !_commitPort()) return;
    ref.read(sessionProvider.notifier).toggle();
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider);
    final showDiag = ref.watch(settingsProvider.select((s) => s.showDiagnostics));
    final running = session.running;
    final color = switch (session.state) {
      SessionState.playing => const Color(0xFF3DDC84),
      SessionState.interrupted || SessionState.error => const Color(0xFFFF6B5B),
      SessionState.waiting || SessionState.receiving => const Color(0xFFFFC857),
      SessionState.idle => Colors.white38,
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [Color(0xE0000000), Color(0x00000000)],
        ),
      ),
      child: Row(
        children: [
          FilledButton.icon(
            key: const ValueKey('start-stop'),
            onPressed: _toggle,
            icon: Icon(running ? Icons.stop : Icons.play_arrow),
            label: Text(running ? 'Stop' : 'Start'),
            style: FilledButton.styleFrom(
              backgroundColor: running ? const Color(0xFF8A2B22) : const Color(0xFF1F7A4D),
              foregroundColor: Colors.white,
              minimumSize: const Size(110, 44),
            ),
          ),
          const SizedBox(width: 12),
          SizedBox(
            width: 120,
            child: TextField(
              key: const ValueKey('port-field'),
              controller: _port,
              enabled: !running,
              keyboardType: TextInputType.number,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(5),
              ],
              onSubmitted: (_) => _commitPort(),
              decoration: InputDecoration(
                labelText: 'UDP port',
                errorText: _portError,
                isDense: true,
                border: const OutlineInputBorder(),
              ),
            ),
          ),
          const SizedBox(width: 16),
          Icon(Icons.circle, size: 12, color: color),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              statusLabel(session),
              key: const ValueKey('status-label'),
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontSize: 16),
            ),
          ),
          const Spacer(),
          IconButton(
            tooltip: 'Receiver settings',
            onPressed: running
                ? null
                : () => showDialog<bool>(
                    context: context,
                    builder: (_) => const ReceiverSettingsDialog(),
                  ),
            icon: const Icon(Icons.settings_ethernet),
          ),
          IconButton(
            key: const ValueKey('diagnostics-toggle'),
            tooltip: 'Diagnostics (D)',
            isSelected: showDiag,
            onPressed: () => ref.read(settingsProvider.notifier).toggleDiagnostics(),
            icon: const Icon(Icons.monitor_heart_outlined),
          ),
          IconButton(
            tooltip: 'Fullscreen (F)',
            onPressed: () => ref.read(videoChannelProvider).toggleFullScreen(),
            icon: const Icon(Icons.fullscreen),
          ),
        ],
      ),
    );
  }
}
