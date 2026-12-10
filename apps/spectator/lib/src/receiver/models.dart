// SPDX-License-Identifier: GPL-2.0-or-later
/// Plain Dart models for the receiver control plane. They mirror the JSON
/// produced by the Rust core (`rust/src/ffi.rs`) and never carry video.
library;

enum SessionState { idle, waiting, receiving, playing, interrupted, error }

SessionState _parseState(Object? v) =>
    SessionState.values.firstWhere((s) => s.name == v, orElse: () => SessionState.error);

class ReceiverSettings {
  const ReceiverSettings({
    this.port = defaultPort,
    this.bindAddress = '',
    this.sourceFilter = '',
    this.preferHardware = true,
  });

  static const int defaultPort = 3000;

  final int port;

  /// Empty = all interfaces.
  final String bindAddress;

  /// Empty = accept any sender.
  final String sourceFilter;
  final bool preferHardware;

  ReceiverSettings copyWith({int? port, String? bindAddress, String? sourceFilter, bool? preferHardware}) =>
      ReceiverSettings(
        port: port ?? this.port,
        bindAddress: bindAddress ?? this.bindAddress,
        sourceFilter: sourceFilter ?? this.sourceFilter,
        preferHardware: preferHardware ?? this.preferHardware,
      );

  @override
  bool operator ==(Object other) =>
      other is ReceiverSettings &&
      other.port == port &&
      other.bindAddress == bindAddress &&
      other.sourceFilter == sourceFilter &&
      other.preferHardware == preferHardware;

  @override
  int get hashCode => Object.hash(port, bindAddress, sourceFilter, preferHardware);
}

/// Throttled diagnostics snapshot. Null means "not measured / not available".
class SessionStatus {
  const SessionStatus({
    required this.state,
    this.error,
    this.listenAddress,
    this.backend,
    this.codec,
    this.width,
    this.height,
    this.hardwareDecoding,
    this.pixelFormat,
    this.datagrams = 0,
    this.bytes = 0,
    this.filteredDatagrams = 0,
    this.bitrateBps,
    this.datagramRate,
    this.accessUnits = 0,
    this.decodedFrames = 0,
    this.decodedFps,
    this.renderedFrames = 0,
    this.renderedFps,
    this.droppedStaleFrames = 0,
    this.reshownFrames = 0,
    this.emptyDisplayFrames = 0,
    this.corruptFrames = 0,
    this.decodeErrors = 0,
    this.parserErrors = 0,
    this.queueDepth = 0,
    this.queueCapacity = 0,
    this.queueOverflowDatagrams = 0,
    this.lateDroppedDatagrams = 0,
    this.avgDecodeMs,
    this.decoderResets = 0,
    this.msSinceDatagram,
    this.msSinceFrame,
    this.uptimeMs = 0,
  });

  static const idle = SessionStatus(state: SessionState.idle);

  final SessionState state;
  final String? error;
  final String? listenAddress;
  final String? backend;
  final String? codec;
  final int? width;
  final int? height;
  final bool? hardwareDecoding;

  /// Buffer format handed to the display: "420v" (NV12, Flutter converts
  /// with BT.601) or "BGRA" (converted in the decoder with the stream's
  /// own matrix; experimental, NOBAIR_DJI_COLOUR=bgra).
  final String? pixelFormat;
  final int datagrams;
  final int bytes;
  final int filteredDatagrams;
  final double? bitrateBps;
  final double? datagramRate;
  final int accessUnits;
  final int decodedFrames;
  final double? decodedFps;
  final int renderedFrames;
  final double? renderedFps;
  final int droppedStaleFrames;

  /// Display frames that repeated the previous picture (nothing newer).
  final int reshownFrames;

  /// Display frames that got no picture at all (would paint black).
  final int emptyDisplayFrames;
  final int corruptFrames;
  final int decodeErrors;
  final int parserErrors;
  final int queueDepth;
  final int queueCapacity;
  final int queueOverflowDatagrams;

  /// Dropped because decoding fell behind (waited over 300 ms in the queue); decoding restarts at a keyframe.
  final int lateDroppedDatagrams;
  final double? avgDecodeMs;
  final int decoderResets;
  final int? msSinceDatagram;
  final int? msSinceFrame;
  final int uptimeMs;

  double? get aspectRatio => (width != null && height != null && height! > 0) ? width! / height! : null;

  factory SessionStatus.fromJson(Map<String, Object?> j) {
    int i(String k) => (j[k] as num?)?.toInt() ?? 0;
    int? oi(String k) => (j[k] as num?)?.toInt();
    double? od(String k) => (j[k] as num?)?.toDouble();
    return SessionStatus(
      state: _parseState(j['state']),
      error: j['error'] as String?,
      listenAddress: j['listen_address'] as String?,
      backend: j['backend'] as String?,
      codec: j['codec'] as String?,
      width: oi('width'),
      height: oi('height'),
      hardwareDecoding: j['hardware_decoding'] as bool?,
      pixelFormat: j['pixel_format'] as String?,
      datagrams: i('datagrams'),
      bytes: i('bytes'),
      filteredDatagrams: i('filtered_datagrams'),
      bitrateBps: od('bitrate_bps'),
      datagramRate: od('datagram_rate'),
      accessUnits: i('access_units'),
      decodedFrames: i('decoded_frames'),
      decodedFps: od('decoded_fps'),
      renderedFrames: i('rendered_frames'),
      renderedFps: od('rendered_fps'),
      droppedStaleFrames: i('dropped_stale_frames'),
      reshownFrames: i('reshown_frames'),
      emptyDisplayFrames: i('empty_display_frames'),
      corruptFrames: i('corrupt_frames'),
      decodeErrors: i('decode_errors'),
      parserErrors: i('parser_errors'),
      queueDepth: i('queue_depth'),
      queueCapacity: i('queue_capacity'),
      queueOverflowDatagrams: i('queue_overflow_datagrams'),
      lateDroppedDatagrams: i('late_dropped_datagrams'),
      avgDecodeMs: od('avg_decode_ms'),
      decoderResets: i('decoder_resets'),
      msSinceDatagram: oi('ms_since_datagram'),
      msSinceFrame: oi('ms_since_frame'),
      uptimeMs: i('uptime_ms'),
    );
  }
}
