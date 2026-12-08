// SPDX-License-Identifier: GPL-2.0-or-later
import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'models.dart';

/// Control-plane access to the receiver. The real implementation calls the
/// Rust core through its C ABI; tests use a fake.
abstract interface class ReceiverBackend {
  /// Throws [ReceiverException] with a user-readable message on failure.
  void start(ReceiverSettings settings);
  void stop();
  SessionStatus status();
}

class ReceiverException implements Exception {
  ReceiverException(this.message);
  final String message;
  @override
  String toString() => message;
}

// Native bindings. No native asset declares these symbols, so Dart resolves
// them from the process: the Rust core is linked into the app executable
// (macos/Runner/Configs/RustCore.xcconfig).
@Native<Int32 Function(Uint16, Pointer<Uint8>, Pointer<Uint8>, Int32, Pointer<Uint8>, Size)>(
  symbol: 'fpv_receiver_start',
  isLeaf: true,
)
external int _fpvReceiverStart(
  int port,
  Pointer<Uint8> bind,
  Pointer<Uint8> filter,
  int preferHardware,
  Pointer<Uint8> err,
  int errLen,
);

@Native<Void Function()>(symbol: 'fpv_receiver_stop')
external void _fpvReceiverStop();

@Native<Pointer<Uint8> Function()>(symbol: 'fpv_receiver_status_json')
external Pointer<Uint8> _fpvReceiverStatusJson();

@Native<Void Function(Pointer<Uint8>)>(symbol: 'fpv_string_free')
external void _fpvStringFree(Pointer<Uint8> s);

/// Calls are synchronous and short: start binds a socket and opens the
/// decoder; stop joins two threads that poll every 50 ms.
///
/// Strings cross as NUL-terminated UTF-8 in Dart-owned Uint8Lists passed
/// with `.address` to a leaf call, so no native allocator package is needed.
class FfiReceiverBackend implements ReceiverBackend {
  static Uint8List _cString(String s) {
    final bytes = utf8.encode(s);
    return Uint8List(bytes.length + 1)..setRange(0, bytes.length, bytes);
  }

  static String _fromCString(Uint8List buf) {
    final end = buf.indexOf(0);
    return utf8.decode(buf.sublist(0, end < 0 ? buf.length : end), allowMalformed: true);
  }

  @override
  void start(ReceiverSettings s) {
    final bind = _cString(s.bindAddress.trim());
    final filter = _cString(s.sourceFilter.trim());
    final err = Uint8List(512);
    final rc = _fpvReceiverStart(
      s.port,
      bind.address,
      filter.address,
      s.preferHardware ? 1 : 0,
      err.address,
      err.length,
    );
    if (rc != 0) throw ReceiverException(_fromCString(err));
  }

  @override
  void stop() => _fpvReceiverStop();

  @override
  SessionStatus status() {
    final p = _fpvReceiverStatusJson();
    if (p == nullptr) {
      return const SessionStatus(state: SessionState.error, error: 'status unavailable');
    }
    try {
      var len = 0;
      while (p[len] != 0) {
        len++;
      }
      final json = utf8.decode(p.asTypedList(len));
      return SessionStatus.fromJson(jsonDecode(json) as Map<String, Object?>);
    } finally {
      _fpvStringFree(p);
    }
  }
}
