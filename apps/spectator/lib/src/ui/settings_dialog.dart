// SPDX-License-Identifier: GPL-2.0-or-later
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/settings.dart';

/// Optional network settings. Never changes system network configuration.
class ReceiverSettingsDialog extends ConsumerStatefulWidget {
  const ReceiverSettingsDialog({super.key});

  @override
  ConsumerState<ReceiverSettingsDialog> createState() => _State();
}

class _State extends ConsumerState<ReceiverSettingsDialog> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _bind;
  late final TextEditingController _filter;
  late bool _hw;

  @override
  void initState() {
    super.initState();
    final r = ref.read(settingsProvider).receiver;
    _bind = TextEditingController(text: r.bindAddress);
    _filter = TextEditingController(text: r.sourceFilter);
    _hw = r.preferHardware;
  }

  @override
  void dispose() {
    _bind.dispose();
    _filter.dispose();
    super.dispose();
  }

  void _save() {
    if (!_form.currentState!.validate()) return;
    final n = ref.read(settingsProvider.notifier);
    n.setReceiver(
      ref
          .read(settingsProvider)
          .receiver
          .copyWith(
            bindAddress: _bind.text.trim(),
            sourceFilter: _filter.text.trim(),
            preferHardware: _hw,
          ),
    );
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Receiver settings'),
      content: Form(
        key: _form,
        child: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                key: const ValueKey('bind-field'),
                controller: _bind,
                decoration: const InputDecoration(
                  labelText: 'Listen on local address (optional)',
                  helperText: 'Empty = all interfaces. Example: 192.168.77.2',
                ),
                validator: (v) => validateOptionalIp(v ?? ''),
              ),
              const SizedBox(height: 12),
              TextFormField(
                key: const ValueKey('filter-field'),
                controller: _filter,
                decoration: const InputDecoration(
                  labelText: 'Only accept video from (optional)',
                  helperText: 'Empty = any sender. Example: 192.168.77.1',
                ),
                validator: (v) => validateOptionalIp(v ?? ''),
              ),
              const SizedBox(height: 12),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Prefer hardware decoding'),
                value: _hw,
                onChanged: (v) => setState(() => _hw = v),
              ),
              const Text(
                'Changes apply the next time the receiver starts.',
                style: TextStyle(fontSize: 12, color: Colors.white60),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
        FilledButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }
}
