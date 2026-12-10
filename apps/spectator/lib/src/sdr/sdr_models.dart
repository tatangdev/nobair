// SPDX-License-Identifier: GPL-2.0-or-later
/// Analog receiver models: our session JSON plus Kepyur's radio
/// status under "radio" (native/sdr, Kepyur radio.cpp status_json).
library;

import 'channels.dart';

enum Diversity { one, combine, best }

/// An analog channel by its frequency.
/// How close two frequencies must be to count as the same channel: a scan tunes to the carrier it measured
/// (5917.69 for R8, say). Channels this close (R3 5732 / B1 5733) are the same signal to the receiver.
const sameChannelMhz = 1.5;

class ChannelRef {
  const ChannelRef(this.mhz, {this.name});
  final double mhz;

  /// Which named channel, when known (5880 MHz is both R7 and F8).
  final String? name;
  double get hz => mhz * 1e6;
  String get label => name == null ? channelLabel(mhz) : '$name · ${mhz.round()} MHz';

  Map<String, Object> toJson() => {'mhz': mhz, 'name': ?name};

  /// Null for anything that is not an analog channel (a saved HDZero one from before 2026-12-10 included).
  static ChannelRef? fromJson(Object? j) {
    if (j is! Map) return null;
    final m = (j['mhz'] as num?)?.toDouble();
    if (m == null || j['system'] == 'hdzero') return null;
    final n = j['name'];
    return ChannelRef(m, name: n is String && n.isNotEmpty ? n : null);
  }

  /// The same channel ([sameChannelMhz]); the name does not count.
  @override
  bool operator ==(Object other) => other is ChannelRef && (other.mhz - mhz).abs() < sameChannelMhz;

  // Equality has a tolerance, so equal refs can round differently: one bucket (the lists are a few entries).
  @override
  int get hashCode => 0;
}

class Pilot {
  const Pilot({required this.mhz, this.name = '', this.std = '', this.bars = 0, this.ageS = 0});
  final double mhz;
  final String name;
  final String std; // NTSC / PAL
  final int bars; // 1..4
  final int ageS;

  ChannelRef get ref => ChannelRef(mhz);
  String get label => name.isNotEmpty ? '$name · ${mhz.round()} MHz' : channelLabel(mhz);
  String get systemLabel => std.isEmpty || std == '?' ? 'Analog' : std;

  factory Pilot.fromJson(Map<String, Object?> j) => Pilot(
    mhz: (j['mhz'] as num?)?.toDouble() ?? 0,
    name: j['name'] as String? ?? '',
    std: j['std'] as String? ?? '',
    bars: (j['bars'] as num?)?.toInt() ?? 0,
    ageS: (j['age_s'] as num?)?.toInt() ?? 0,
  );

  // What the channel list shows. ageS is left out: it ticks every second
  // and is not displayed, so it must not rebuild the list.
  @override
  bool operator ==(Object other) =>
      other is Pilot && other.mhz == mhz && other.name == name && other.std == std && other.bars == bars;
  @override
  int get hashCode => Object.hash(mhz, name, std, bars);
}

class WatchInfo {
  const WatchInfo({
    required this.mhz,
    this.name = '',
    this.locked = false,
    this.fps = 0,
    this.bars = 0,
    this.antennas = 1,
    this.latencyMs,
    this.dropped = 0,
    this.usb = 'ok',
  });
  final double mhz;
  final String name;
  final bool locked;
  final double fps;
  final int bars;
  final int antennas;
  final double? latencyMs;
  final int dropped;
  final String usb;

  factory WatchInfo.fromJson(Map<String, Object?> j) => WatchInfo(
    mhz: (j['mhz'] as num?)?.toDouble() ?? 0,
    name: j['name'] as String? ?? '',
    locked: j['locked'] == true,
    fps: (j['fps'] as num?)?.toDouble() ?? 0,
    bars: (j['bars'] as num?)?.toInt() ?? 0,
    antennas: (j['antennas'] as num?)?.toInt() ?? 1,
    latencyMs: (j['latency_ms'] as num?)?.toDouble(),
    dropped: (j['dropped'] as num?)?.toInt() ?? 0,
    usb: j['usb'] as String? ?? 'ok',
  );
}

class RadioStatus {
  const RadioStatus({
    this.open = false,
    this.usb3 = false,
    this.chip = '',
    this.mode = 'idle',
    this.freqHz = 0,
    this.scanStep,
    this.scanSteps,
    this.watch,
    this.std,
    this.antSnrDb = const [],
    this.pilots = const [],
    this.usbUnstable = false,
    this.dspLoad,
    this.dropped = 0,
    this.reopens = 0,
  });
  final bool open;
  final bool usb3;
  final String chip;
  final String mode; // idle | scan | watch | test
  final double freqHz;
  final int? scanStep;
  final int? scanSteps;
  final WatchInfo? watch;
  final String? std;
  final List<double> antSnrDb;
  final List<Pilot> pilots;
  final bool usbUnstable;
  final double? dspLoad;
  final int dropped;
  final int reopens;

  bool get scanning => mode == 'scan';

  factory RadioStatus.fromJson(Map<String, Object?> j) {
    final video = j['video'];
    final snr = j['ant_snr_db'];
    return RadioStatus(
      open: j['open'] == true,
      usb3: j['usb3'] == true,
      chip: j['chip'] as String? ?? '',
      mode: j['mode'] as String? ?? 'idle',
      freqHz: (j['freq_hz'] as num?)?.toDouble() ?? 0,
      scanStep: (j['scan_step'] as num?)?.toInt(),
      scanSteps: (j['scan_steps'] as num?)?.toInt(),
      watch: j['watch'] is Map ? WatchInfo.fromJson((j['watch'] as Map).cast<String, Object?>()) : null,
      std: video is Map ? video['std'] as String? : null,
      antSnrDb: snr is List ? snr.whereType<num>().map((e) => e.toDouble()).toList() : const [],
      pilots: (j['pilots'] is List)
          ? (j['pilots'] as List).whereType<Map>().map((m) => Pilot.fromJson(m.cast<String, Object?>())).toList()
          : const [],
      usbUnstable: j['usb_unstable'] == true,
      dspLoad: (j['dsp_load'] as num?)?.toDouble(),
      dropped: (j['dropped'] as num?)?.toInt() ?? 0,
      reopens: (j['reopens'] as num?)?.toInt() ?? 0,
    );
  }
}

enum SdrPhase { off, opening, ready, error, stopped }

class SdrStatus {
  const SdrStatus({
    this.phase = SdrPhase.off,
    this.error,
    this.frames = 0,
    this.fps,
    this.msSinceFrame,
    this.width,
    this.height,
    this.rendered = 0,
    this.renderedFps,
    this.keepLastFrame,
    this.radio,
  });
  static const off = SdrStatus();

  final SdrPhase phase;
  final String? error;
  final int frames;
  final double? fps;
  final int? msSinceFrame;
  final int? width;
  final int? height;
  final int rendered;

  /// Frames the screen actually took per second (not decoder output).
  final double? renderedFps;

  /// The keep-last-frame value the native session runs with.
  final bool? keepLastFrame;
  final RadioStatus? radio;

  double? get aspectRatio => (width != null && height != null && height! > 0) ? width! / height! : null;

  factory SdrStatus.fromJson(Map<String, Object?> j) => SdrStatus(
    phase: switch (j['phase']) {
      'opening' => SdrPhase.opening,
      'ready' => SdrPhase.ready,
      'error' => SdrPhase.error,
      'stopped' => SdrPhase.stopped,
      _ => SdrPhase.off,
    },
    error: j['error'] as String?,
    frames: (j['frames'] as num?)?.toInt() ?? 0,
    fps: (j['fps'] as num?)?.toDouble(),
    msSinceFrame: (j['ms_since_frame'] as num?)?.toInt(),
    width: (j['width'] as num?)?.toInt(),
    height: (j['height'] as num?)?.toInt(),
    rendered: (j['rendered'] as num?)?.toInt() ?? 0,
    renderedFps: (j['rendered_fps'] as num?)?.toDouble(),
    keepLastFrame: j['keep_last_frame'] as bool?,
    radio: j['radio'] is Map ? RadioStatus.fromJson((j['radio'] as Map).cast<String, Object?>()) : null,
  );
}

class SdrSettings {
  const SdrSettings({this.diversity = Diversity.combine, this.colourFilter = false});
  final Diversity diversity;
  final bool colourFilter;

  SdrSettings copyWith({Diversity? diversity, bool? colourFilter}) =>
      SdrSettings(diversity: diversity ?? this.diversity, colourFilter: colourFilter ?? this.colourFilter);
}
