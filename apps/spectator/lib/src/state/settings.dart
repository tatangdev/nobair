// SPDX-License-Identifier: GPL-2.0-or-later
import 'dart:convert';
import 'dart:io' show InternetAddress;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../receiver/models.dart';
import '../sdr/sdr_models.dart';

/// Provided in main() after SharedPreferences has loaded.
final sharedPreferencesProvider = Provider<SharedPreferences>(
  (ref) => throw UnimplementedError('override sharedPreferencesProvider'),
);

enum Source { dji, sdr }

extension SourceInfo on Source {
  int get slot => index; // texture slot in the core
  Source get other => this == Source.dji ? Source.sdr : Source.dji;
}

enum LayoutMode { single, sideBySide, pip }

class AppSettings {
  const AppSettings({
    this.receiver = const ReceiverSettings(),
    this.sdr = const SdrSettings(),
    this.layout = LayoutMode.sideBySide,
    this.mainSource = Source.dji,
    this.keepLastFrame = true,
    this.diagnostics = const {},
    this.showReadout = true,
    this.recent = const [],
  });
  final ReceiverSettings receiver;
  final SdrSettings sdr;
  final LayoutMode layout;
  final Source mainSource;
  final bool keepLastFrame;

  /// Sources whose diagnostics panel is open (each tile has its own).
  final Set<Source> diagnostics;
  bool get showDiagnostics => diagnostics.isNotEmpty;
  final bool showReadout;

  /// Most recent first; the first one is "last used".
  final List<ChannelRef> recent;
  ChannelRef? get lastChannel => recent.isEmpty ? null : recent.first;

  AppSettings copyWith({
    ReceiverSettings? receiver,
    SdrSettings? sdr,
    LayoutMode? layout,
    Source? mainSource,
    bool? keepLastFrame,
    Set<Source>? diagnostics,
    bool? showReadout,
    List<ChannelRef>? recent,
  }) => AppSettings(
    receiver: receiver ?? this.receiver,
    sdr: sdr ?? this.sdr,
    layout: layout ?? this.layout,
    mainSource: mainSource ?? this.mainSource,
    keepLastFrame: keepLastFrame ?? this.keepLastFrame,
    diagnostics: diagnostics ?? this.diagnostics,
    showReadout: showReadout ?? this.showReadout,
    recent: recent ?? this.recent,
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

const maxRecent = 5;

class SettingsNotifier extends Notifier<AppSettings> {
  static const _kPort = 'receiver.port';
  static const _kBind = 'receiver.bindAddress';
  static const _kFilter = 'receiver.sourceFilter';
  static const _kHw = 'receiver.preferHardware';
  static const _kDiag = 'ui.diagnostics';
  static const _kLayout = 'ui.layout';
  static const _kMain = 'ui.mainSource';
  static const _kKeep = 'video.keepLastFrame';
  static const _kReadout = 'ui.showReadout';
  static const _kDiv = 'sdr.diversity';
  static const _kComb = 'sdr.colourFilter';
  static const _kHdz = 'sdr.hdzFormat';
  static const _kRecent = 'sdr.recent';

  SharedPreferences get _p => ref.read(sharedPreferencesProvider);

  @override
  AppSettings build() {
    try {
      return _read(_p);
    } catch (_) {
      // A saved value of the wrong type (older version, hand-edited plist)
      // must not stop the app from starting: fall back to defaults.
      return const AppSettings();
    }
  }

  AppSettings _read(SharedPreferences p) {
    final port = p.getInt(_kPort);
    T byName<T extends Enum>(List<T> values, String? name, T fallback) =>
        values.where((v) => v.name == name).firstOrNull ?? fallback;
    List<ChannelRef> recent = const [];
    final raw = p.getString(_kRecent);
    if (raw != null) {
      try {
        recent = (jsonDecode(raw) as List).map(ChannelRef.fromJson).whereType<ChannelRef>().take(maxRecent).toList();
      } catch (_) {}
    }
    final fmt = p.getString(_kHdz);
    return AppSettings(
      receiver: ReceiverSettings(
        port: (port != null && port >= 1 && port <= 65535) ? port : ReceiverSettings.defaultPort,
        bindAddress: p.getString(_kBind) ?? '',
        sourceFilter: p.getString(_kFilter) ?? '',
        preferHardware: p.getBool(_kHw) ?? true,
      ),
      sdr: SdrSettings(
        diversity: byName(Diversity.values, p.getString(_kDiv), Diversity.combine),
        colourFilter: p.getBool(_kComb) ?? false,
        hdzFormat: hdzFormats.containsKey(fmt) ? fmt! : 'auto',
      ),
      layout: byName(LayoutMode.values, p.getString(_kLayout), LayoutMode.sideBySide),
      mainSource: byName(Source.values, p.getString(_kMain), Source.dji),
      keepLastFrame: p.getBool(_kKeep) ?? true,
      diagnostics: {
        for (final n in p.getStringList(_kDiag) ?? const <String>[]) ...Source.values.where((s) => s.name == n),
      },
      showReadout: p.getBool(_kReadout) ?? true,
      recent: recent,
    );
  }

  Future<void> setReceiver(ReceiverSettings r) async {
    state = state.copyWith(receiver: r);
    await _p.setInt(_kPort, r.port);
    await _p.setString(_kBind, r.bindAddress.trim());
    await _p.setString(_kFilter, r.sourceFilter.trim());
    await _p.setBool(_kHw, r.preferHardware);
  }

  Future<void> setSdr(SdrSettings s) async {
    state = state.copyWith(sdr: s);
    await _p.setString(_kDiv, s.diversity.name);
    await _p.setBool(_kComb, s.colourFilter);
    await _p.setString(_kHdz, s.hdzFormat);
  }

  Future<void> setLayout(LayoutMode m) async {
    state = state.copyWith(layout: m);
    await _p.setString(_kLayout, m.name);
  }

  Future<void> setMainSource(Source s) async {
    state = state.copyWith(mainSource: s);
    await _p.setString(_kMain, s.name);
  }

  Future<void> swap() => setMainSource(state.mainSource.other);

  Future<void> setKeepLastFrame(bool v) async {
    state = state.copyWith(keepLastFrame: v);
    await _p.setBool(_kKeep, v);
  }

  Future<void> setShowReadout(bool v) async {
    state = state.copyWith(showReadout: v);
    await _p.setBool(_kReadout, v);
  }

  /// Toolbar / D key: all panels on, or all off if any is open.
  Future<void> toggleDiagnostics() => _setDiagnostics(state.diagnostics.isEmpty ? Source.values.toSet() : const {});

  /// A tile's own button: only that tile.
  Future<void> toggleDiagnosticsFor(Source s) {
    final d = {...state.diagnostics};
    d.contains(s) ? d.remove(s) : d.add(s);
    return _setDiagnostics(d);
  }

  Future<void> _setDiagnostics(Set<Source> d) async {
    state = state.copyWith(diagnostics: d);
    await _p.setStringList(_kDiag, d.map((e) => e.name).toList());
  }

  /// Remember a channel that showed video (most recent first, no duplicates).
  Future<void> rememberChannel(ChannelRef c) async {
    if (state.recent.isNotEmpty && state.recent.first == c) return;
    final list = [c, ...state.recent.where((r) => r != c)].take(maxRecent).toList();
    state = state.copyWith(recent: list);
    await _p.setString(_kRecent, jsonEncode(list.map((e) => e.toJson()).toList()));
  }
}

final settingsProvider = NotifierProvider<SettingsNotifier, AppSettings>(SettingsNotifier.new);
