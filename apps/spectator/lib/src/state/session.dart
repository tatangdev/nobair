// SPDX-License-Identifier: GPL-2.0-or-later
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/native.dart';
import '../receiver/models.dart';
import '../receiver/receiver_backend.dart';
import 'settings.dart';

final receiverBackendProvider = Provider<ReceiverBackend>((ref) => FfiReceiverBackend());

/// How often diagnostics are pulled from the core. Far below the video frame
/// rate; video itself never goes through this state.
const statusPollInterval = Duration(milliseconds: 250);

class SessionView {
  const SessionView({this.running = false, this.status = SessionStatus.idle, this.startError, this.keepLastFrame});
  final bool running;

  /// The keep-last-frame value this session was started with (the native
  /// side does not change it mid-session).
  final bool? keepLastFrame;
  final SessionStatus status;

  /// Synchronous start failure (bad address, port in use, decoder missing).
  final String? startError;

  SessionState get state => startError != null ? SessionState.error : status.state;
  String? get error => startError ?? status.error;
}

/// DJI (Cosmostreamer) session.
class SessionController extends Notifier<SessionView> {
  Timer? _poll;
  ReceiverBackend get _backend => ref.read(receiverBackendProvider);

  @override
  SessionView build() {
    ref.onDispose(() => _poll?.cancel());
    return const SessionView();
  }

  void start() {
    final s = ref.read(settingsProvider);
    try {
      _backend.start(s.receiver, keepLastFrame: s.keepLastFrame);
    } on NativeException catch (e) {
      _poll?.cancel();
      state = SessionView(startError: e.message);
      return;
    }
    state = SessionView(running: true, status: _backend.status(), keepLastFrame: s.keepLastFrame);
    _poll?.cancel();
    _poll = Timer.periodic(statusPollInterval, (_) => refresh());
  }

  void stop() {
    _poll?.cancel();
    _poll = null;
    _backend.stop();
    state = const SessionView();
  }

  void toggle() => state.running ? stop() : start();

  void refresh() {
    if (!state.running) return;
    state = SessionView(running: true, status: _backend.status(), keepLastFrame: state.keepLastFrame);
  }
}

final sessionProvider = NotifierProvider<SessionController, SessionView>(SessionController.new);
