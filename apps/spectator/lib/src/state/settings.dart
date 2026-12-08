// SPDX-License-Identifier: GPL-2.0-or-later
import 'dart:io' show InternetAddress;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../receiver/models.dart';

/// Provided in main() after SharedPreferences has loaded.
final sharedPreferencesProvider = Provider<SharedPreferences>(
  (ref) => throw UnimplementedError('override sharedPreferencesProvider'),
);

class AppSettings {
  const AppSettings({this.receiver = const ReceiverSettings(), this.showDiagnostics = false});
  final ReceiverSettings receiver;
  final bool showDiagnostics;

  AppSettings copyWith({ReceiverSettings? receiver, bool? showDiagnostics}) => AppSettings(
    receiver: receiver ?? this.receiver,
    showDiagnostics: showDiagnostics ?? this.showDiagnostics,
  );
}

/// Validation shared by the UI fields. Returns null when valid.
String? validatePort(String text) {
  final v = int.tryParse(text.trim());
  if (v == null || v < 1 || v > 65535) return 'Port must be 1-65535';
  return null;
}

String? validateOptionalIp(String text) {
  final t = text.trim();
  if (t.isEmpty) return null;
  return InternetAddress.tryParse(t) == null ? 'Not a valid IP address' : null;
}

class SettingsNotifier extends Notifier<AppSettings> {
  static const _kPort = 'receiver.port';
  static const _kBind = 'receiver.bindAddress';
  static const _kFilter = 'receiver.sourceFilter';
  static const _kHw = 'receiver.preferHardware';
  static const _kDiag = 'ui.showDiagnostics';

  SharedPreferences get _prefs => ref.read(sharedPreferencesProvider);

  @override
  AppSettings build() {
    final p = _prefs;
    final port = p.getInt(_kPort);
    return AppSettings(
      receiver: ReceiverSettings(
        port: (port != null && port >= 1 && port <= 65535) ? port : ReceiverSettings.defaultPort,
        bindAddress: p.getString(_kBind) ?? '',
        sourceFilter: p.getString(_kFilter) ?? '',
        preferHardware: p.getBool(_kHw) ?? true,
      ),
      showDiagnostics: p.getBool(_kDiag) ?? false,
    );
  }

  Future<void> setReceiver(ReceiverSettings r) async {
    state = state.copyWith(receiver: r);
    await _prefs.setInt(_kPort, r.port);
    await _prefs.setString(_kBind, r.bindAddress.trim());
    await _prefs.setString(_kFilter, r.sourceFilter.trim());
    await _prefs.setBool(_kHw, r.preferHardware);
  }

  Future<void> toggleDiagnostics() async {
    state = state.copyWith(showDiagnostics: !state.showDiagnostics);
    await _prefs.setBool(_kDiag, state.showDiagnostics);
  }
}

final settingsProvider = NotifierProvider<SettingsNotifier, AppSettings>(SettingsNotifier.new);
