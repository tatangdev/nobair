// SPDX-License-Identifier: GPL-2.0-or-later
/// `@Native` bindings to the Rust core's C ABI (rust/include/fpv_core.h).
/// No native asset declares these symbols, so Dart resolves them from the
/// process: the core is linked into the app executable
/// (macos/Runner/Configs/RustCore.xcconfig). Control plane only: video goes
/// Rust -> platform texture, never through here.
library;

import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

// ---- DJI ----
@Native<Int32 Function(Uint16, Pointer<Uint8>, Pointer<Uint8>, Int32, Int32, Pointer<Uint8>, Size)>(
  symbol: 'fpv_receiver_start',
  isLeaf: true,
)
external int fpvReceiverStart(
  int port,
  Pointer<Uint8> bind,
  Pointer<Uint8> filter,
  int preferHardware,
  int keepLastFrame,
  Pointer<Uint8> err,
  int errLen,
);

@Native<Void Function()>(symbol: 'fpv_receiver_stop')
external void fpvReceiverStop();

@Native<Pointer<Uint8> Function()>(symbol: 'fpv_receiver_status_json')
external Pointer<Uint8> fpvReceiverStatusJson();

// ---- analog / HDZero ----
@Native<Int32 Function(Double, Int32, Int32, Int32, Pointer<Uint8>, Int32, Pointer<Uint8>, Size)>(
  symbol: 'fpv_sdr_session_start',
  isLeaf: true,
)
external int fpvSdrStart(
  double watchHz,
  int watchKind,
  int diversity,
  int comb,
  Pointer<Uint8> hdzFormat,
  int keepLastFrame,
  Pointer<Uint8> err,
  int errLen,
);

@Native<Void Function()>(symbol: 'fpv_sdr_session_stop')
external void fpvSdrStop();

@Native<Int32 Function(Int32, Pointer<Uint8>, Size)>(symbol: 'fpv_sdr_session_scan', isLeaf: true)
external int fpvSdrScan(int systems, Pointer<Uint8> err, int errLen);

@Native<Void Function()>(symbol: 'fpv_sdr_session_stop_scan')
external void fpvSdrStopScan();

@Native<Int32 Function(Double, Int32, Pointer<Uint8>, Size)>(symbol: 'fpv_sdr_session_watch', isLeaf: true)
external int fpvSdrWatch(double hz, int kind, Pointer<Uint8> err, int errLen);

@Native<Int32 Function(Int32, Int32, Pointer<Uint8>, Pointer<Uint8>, Size)>(
  symbol: 'fpv_sdr_session_configure',
  isLeaf: true,
)
external int fpvSdrConfigure(int diversity, int comb, Pointer<Uint8> hdzFormat, Pointer<Uint8> err, int errLen);

@Native<Pointer<Uint8> Function()>(symbol: 'fpv_sdr_session_status_json')
external Pointer<Uint8> fpvSdrStatusJson();

@Native<Void Function(Pointer<Uint8>)>(symbol: 'fpv_string_free')
external void fpvStringFree(Pointer<Uint8> s);

// ---- helpers ----

/// NUL-terminated UTF-8 in a Dart-owned buffer (passed with `.address` to
/// leaf calls, so no native allocator is needed).
Uint8List cString(String s) {
  final bytes = utf8.encode(s);
  return Uint8List(bytes.length + 1)..setRange(0, bytes.length, bytes);
}

String fromCBuffer(Uint8List buf) {
  final end = buf.indexOf(0);
  return utf8.decode(buf.sublist(0, end < 0 ? buf.length : end), allowMalformed: true);
}

/// Read and free a string returned by the core.
Map<String, Object?>? takeJson(Pointer<Uint8> p) {
  if (p == nullptr) return null;
  try {
    var len = 0;
    while (p[len] != 0) {
      len++;
    }
    return jsonDecode(utf8.decode(p.asTypedList(len))) as Map<String, Object?>;
  } finally {
    fpvStringFree(p);
  }
}

/// Error raised from a native call, with a user-readable message.
class NativeException implements Exception {
  NativeException(this.message);
  final String message;
  @override
  String toString() => message;
}
