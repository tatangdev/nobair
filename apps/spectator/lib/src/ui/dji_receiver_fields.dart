// SPDX-License-Identifier: GPL-2.0-or-later
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/session.dart';
import '../state/settings.dart';
import 'motion.dart';
import 'theme.dart';

/// Where the DJI receiver listens: UDP port, and optionally the local address and the one sender to accept.
/// Saved as typed when valid; errors show on Enter. Locked while DJI runs (it applies at the next start).
/// Never changes system network settings.
class DjiReceiverFields extends ConsumerStatefulWidget {
  const DjiReceiverFields({super.key});
  @override
  ConsumerState<DjiReceiverFields> createState() => _DjiReceiverFieldsState();
}

class _DjiReceiverFieldsState extends ConsumerState<DjiReceiverFields> {
  late final TextEditingController _port, _bind, _filter;
  String? _portError, _bindError, _filterError;

  @override
  void initState() {
    super.initState();
    final r = ref.read(settingsProvider).receiver;
    _port = TextEditingController(text: '${r.port}');
    _bind = TextEditingController(text: r.bindAddress);
    _filter = TextEditingController(text: r.sourceFilter);
  }

  @override
  void dispose() {
    _port.dispose();
    _bind.dispose();
    _filter.dispose();
    super.dispose();
  }

  /// Save the fields as typed when they are all valid, without showing errors (those appear on Enter), so the
  /// port typed is the one the next start uses however the page is left.
  void _saveIfValid(String _) {
    // An error already shown follows the typing, so it goes away once the value is fixed.
    if (_portError != null || _bindError != null || _filterError != null) {
      setState(() {
        if (_portError != null) _portError = validatePort(_port.text);
        if (_bindError != null) _bindError = validateOptionalIp(_bind.text);
        if (_filterError != null) _filterError = validateOptionalIp(_filter.text);
      });
    }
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

  void _validate() => setState(() {
    _portError = validatePort(_port.text);
    _bindError = validateOptionalIp(_bind.text);
    _filterError = validateOptionalIp(_filter.text);
  });

  @override
  Widget build(BuildContext context) {
    final running = ref.watch(sessionProvider.select((v) => v.running));
    InputDecoration deco(String label, String? helper, String? error) =>
        InputDecoration(labelText: label, helperText: helper, errorText: error);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Shake(
          trigger: _portError,
          child: TextField(
            key: const ValueKey('port-field'),
            controller: _port,
            enabled: !running,
            style: T.monoValue.copyWith(fontSize: 14),
            inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(5)],
            decoration: deco('UDP port', 'Cosmostreamer\'s client port (3000 by default)', _portError),
            onChanged: _saveIfValid,
            onSubmitted: (_) => _validate(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          key: const ValueKey('bind-field'),
          controller: _bind,
          enabled: !running,
          onChanged: _saveIfValid,
          onSubmitted: (_) => _validate(),
          style: T.monoValue.copyWith(fontSize: 14),
          decoration: deco('Listen on local address', 'Empty = all interfaces', _bindError),
        ),
        const SizedBox(height: 12),
        TextField(
          key: const ValueKey('filter-field'),
          controller: _filter,
          enabled: !running,
          onChanged: _saveIfValid,
          onSubmitted: (_) => _validate(),
          style: T.monoValue.copyWith(fontSize: 14),
          decoration: deco('Only accept video from', 'Empty = any sender', _filterError),
        ),
        if (running)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text('Stop DJI to change these.', style: T.caption.copyWith(color: C.text3)),
          ),
      ],
    );
  }
}
