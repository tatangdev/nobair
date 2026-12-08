// SPDX-License-Identifier: GPL-2.0-or-later
/// Analog / HDZero receiver models: our session JSON plus Kepyur's radio
/// status under "radio" (native/sdr, Kepyur radio.cpp status_json).
library;

import 'channels.dart';

enum Diversity { one, combine, best }

enum ScanScope { all, analog, hdzero }

extension ScanScopeCode on ScanScope {
  int get code => switch (this) {
    ScanScope.analog => 1,
    ScanScope.hdzero => 2,
    ScanScope.all => 3,
  };
  String get label => switch (this) {
    ScanScope.all => 'All',
    ScanScope.analog => 'Analog',
    ScanScope.hdzero => 'HDZero',
  };
}

/// HDZero formats as Kepyur names them.
const hdzFormats = <String, String>{
  'auto': 'Auto',
  'legacy': 'Legacy',
  '720p60': 'Nano 720',
  '540p90': '540p90',
  '540p60': 'Narrow 540p60',
};

class ChannelRef {
  const ChannelRef(this.mhz, this.system);
  final double mhz;
  final VideoSystem system;
  double get hz => mhz * 1e6;
  String get label => channelLabel(mhz);

  Map<String, Object> toJson() => {'mhz': mhz, 'system': system.name};
  static ChannelRef? fromJson(Object? j) {
    if (j is! Map) return null;
    final m = (j['mhz'] as num?)?.toDouble();
    if (m == null) return null;
    return ChannelRef(m, j['system'] == 'hdzero' ? VideoSystem.hdzero : VideoSystem.analog);
  }

  @override
  bool operator ==(Object other) => other is ChannelRef && (other.mhz - mhz).abs() < 0.5 && other.system == system;
  @override
  int get hashCode => Object.hash(mhz.round(), system);
}

class Pilot {
  const Pilot({required this.system, required this.mhz, this.name = '', this.std = '', this.bars = 0, this.ageS = 0});
  final VideoSystem system;
  final double mhz;
  final String name;
  final String std; // NTSC / PAL for analog, "" for HDZero
  final int bars; // 1..4
  final int ageS;

  ChannelRef get ref => ChannelRef(mhz, system);
  String get label => name.isNotEmpty ? '$name · ${mhz.round()} MHz' : channelLabel(mhz);
  String get systemLabel => system == VideoSystem.hdzero ? 'HDZero' : (std.isEmpty || std == '?' ? 'Analog' : std);

  factory Pilot.fromJson(Map<String, Object?> j) => Pilot(
    system: j['kind'] == 'hdz' ? VideoSystem.hdzero : VideoSystem.analog,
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
      other is Pilot &&
      other.system == system &&
      other.mhz == mhz &&
      other.name == name &&
      other.std == std &&
      other.bars == bars;
  @override
  int get hashCode => Object.hash(system, mhz, name, std, bars);
}

class WatchInfo {
  const WatchInfo({
    required this.system,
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
  final VideoSystem system;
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
    system: j['kind'] == 'hdz' ? VideoSystem.hdzero : VideoSystem.analog,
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
    this.system,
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
  final VideoSystem? system;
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
    system: switch (j['kind']) {
      'analog' => VideoSystem.analog,
      'hdz' => VideoSystem.hdzero,
      _ => null,
    },
    rendered: (j['rendered'] as num?)?.toInt() ?? 0,
    renderedFps: (j['rendered_fps'] as num?)?.toDouble(),
    keepLastFrame: j['keep_last_frame'] as bool?,
    radio: j['radio'] is Map ? RadioStatus.fromJson((j['radio'] as Map).cast<String, Object?>()) : null,
  );
}

class SdrSettings {
  const SdrSettings({this.diversity = Diversity.combine, this.colourFilter = false, this.hdzFormat = 'auto'});
  final Diversity diversity;
  final bool colourFilter;
  final String hdzFormat;

  SdrSettings copyWith({Diversity? diversity, bool? colourFilter, String? hdzFormat}) => SdrSettings(
    diversity: diversity ?? this.diversity,
    colourFilter: colourFilter ?? this.colourFilter,
    hdzFormat: hdzFormat ?? this.hdzFormat,
  );
}
