// SPDX-License-Identifier: GPL-2.0-or-later
import 'dart:ffi';
import 'dart:typed_data';

import '../core/native.dart';
import 'models.dart';

/// DJI (Cosmostreamer raw UDP H.264) control plane. Tests use a fake.
abstract interface class ReceiverBackend {
  /// Throws [NativeException] with a user-readable message on failure.
  void start(ReceiverSettings settings, {required bool keepLastFrame});
  void stop();
  SessionStatus status();
}

/// Calls are synchronous and short: start binds a socket and opens the
/// decoder; stop joins two threads that poll every 50 ms.
class FfiReceiverBackend implements ReceiverBackend {
  @override
  void start(ReceiverSettings s, {required bool keepLastFrame}) {
    final bind = cString(s.bindAddress.trim());
    final filter = cString(s.sourceFilter.trim());
    final err = Uint8List(512);
    final rc = fpvReceiverStart(
      s.port,
      bind.address,
      filter.address,
      1, // always VideoToolbox; the core falls back to software decoding by itself when it is unavailable
      keepLastFrame ? 1 : 0,
      err.address,
      err.length,
    );
    if (rc != 0) throw NativeException(fromCBuffer(err));
  }

  @override
  void stop() => fpvReceiverStop();

  @override
  SessionStatus status() {
    final j = takeJson(fpvReceiverStatusJson());
    return j == null
        ? const SessionStatus(state: SessionState.error, error: 'status unavailable')
        : SessionStatus.fromJson(j);
  }
}
