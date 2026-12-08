// SPDX-License-Identifier: GPL-2.0-or-later
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/native.dart';
import '../sdr/sdr_backend.dart';
import '../sdr/sdr_models.dart';
import 'session.dart' show statusPollInterval;
import 'settings.dart';

final sdrBackendProvider = Provider<SdrBackend>((ref) => FfiSdrBackend());

class SdrView {
  const SdrView({this.running = false, this.status = SdrStatus.off, this.error, this.scanScope = ScanScope.all});
  final bool running;
  final SdrStatus status;

  /// Start or command failure (in addition to status.error from the core).
  final String? error;
  final ScanScope scanScope;

  SdrView copyWith({bool? running, SdrStatus? status, String? error, bool clearError = false, ScanScope? scanScope}) =>
      SdrView(
        running: running ?? this.running,
        status: status ?? this.status,
        error: clearError ? null : (error ?? this.error),
        scanScope: scanScope ?? this.scanScope,
      );
}

/// Analog / HDZero session (Kepyur radio). Polled like the DJI session.
class SdrController extends Notifier<SdrView> {
  Timer? _poll;
  SdrBackend get _b => ref.read(sdrBackendProvider);

  @override
  SdrView build() {
    ref.onDispose(() => _poll?.cancel());
    return const SdrView();
  }

  /// Watch the last used channel if there is one, else scan everything.
  void start() {
    final s = ref.read(settingsProvider);
    try {
      _b.start(s.sdr, watch: s.lastChannel, keepLastFrame: s.keepLastFrame);
    } on NativeException catch (e) {
      _poll?.cancel();
      _poll = null;
      state = SdrView(error: e.message);
      return;
    }
    _pendingConfig = false; // start() already applies the saved settings
    state = SdrView(running: true, status: _b.status());
    _poll?.cancel();
    _poll = Timer.periodic(statusPollInterval, (_) => refresh());
  }

  void stop() {
    _poll?.cancel();
    _poll = null;
    _b.stop();
    state = const SdrView();
  }

  void toggle() => state.running ? stop() : start();

  void _run(void Function() f) {
    try {
      f();
      state = state.copyWith(clearError: true);
    } on NativeException catch (e) {
      state = state.copyWith(error: e.message);
    }
  }

  void scan(ScanScope scope) {
    state = state.copyWith(scanScope: scope);
    _run(() => _b.scan(scope));
  }

  void stopScan() => _run(_b.stopScan);

  void watch(ChannelRef c) => _run(() => _b.watch(c));

  /// Settings changed while the adapter was still opening; applied once it
  /// is ready.
  bool _pendingConfig = false;

  void configure(SdrSettings s) {
    ref.read(settingsProvider.notifier).setSdr(s);
    if (!state.running) return;
    if (state.status.phase == SdrPhase.ready) {
      _run(() => _b.configure(s));
    } else {
      _pendingConfig = true;
    }
  }

  void refresh() {
    if (!state.running) return;
    final st = _b.status();
    state = state.copyWith(status: st);
    if (_pendingConfig && st.phase == SdrPhase.ready) {
      _pendingConfig = false;
      _run(() => _b.configure(ref.read(settingsProvider).sdr));
    }
    // Remember a channel once it shows video.
    final w = st.radio?.watch;
    if (w != null && w.locked && st.frames > 0 && (st.msSinceFrame ?? 1 << 30) < 1000) {
      ref.read(settingsProvider.notifier).rememberChannel(ChannelRef(w.mhz, w.system));
    }
  }
}

final sdrProvider = NotifierProvider<SdrController, SdrView>(SdrController.new);
