// SPDX-License-Identifier: GPL-2.0-or-later
/// What each video tile shows, derived from session state. Pure functions so
/// the rules (never a frozen frame as live, signal lost wording, etc.) are
/// unit-tested without native code.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../receiver/models.dart';
import '../sdr/channels.dart';
import '../sdr/sdr_models.dart';
import 'sdr_session.dart';
import 'session.dart';
import 'settings.dart';

enum TileState { off, opening, waiting, scanning, tuning, receiving, live, weak, lost, error }

extension TileStateInfo on TileState {
  bool get running => this != TileState.off;
  String get pill => switch (this) {
    TileState.off => 'Off',
    TileState.opening => 'Starting',
    TileState.waiting => 'Waiting',
    TileState.scanning => 'Scanning',
    TileState.tuning => 'Tuning',
    TileState.receiving => 'Receiving',
    TileState.live => 'Live',
    TileState.weak => 'Weak signal',
    TileState.lost => 'Signal lost',
    TileState.error => 'Error',
  };
}

class TileView {
  const TileView({
    required this.source,
    required this.state,
    required this.badge,
    this.pillDetail,
    this.title,
    this.message,
    this.readout = const [],
    this.info,
    this.aspect,
    this.showVideo = false,
    this.dimVideo = false,
    this.startable = false,
  });
  final Source source;
  final TileState state;
  final String badge;
  final String? pillDetail;

  /// Centre message (null while live).
  final String? title;
  final String? message;

  /// Link readout lines (analog/HDZero) shown bottom-left.
  final List<String> readout;

  /// One-line stream info (DJI) shown bottom-left.
  final String? info;
  final double? aspect;
  final bool showVideo;

  /// Last frame kept after signal loss: dimmed, never presented as live.
  final bool dimVideo;
  final bool startable;

  // Value equality: status polls that change nothing visible must not
  // rebuild the tiles (see tileProvider).
  @override
  bool operator ==(Object other) =>
      other is TileView &&
      other.source == source &&
      other.state == state &&
      other.badge == badge &&
      other.pillDetail == pillDetail &&
      other.title == title &&
      other.message == message &&
      listEquals(other.readout, readout) &&
      other.info == info &&
      other.aspect == aspect &&
      other.showVideo == showVideo &&
      other.dimVideo == dimVideo &&
      other.startable == startable;

  @override
  int get hashCode => Object.hash(
    source,
    state,
    badge,
    pillDetail,
    title,
    message,
    Object.hashAll(readout),
    info,
    aspect,
    showVideo,
    dimVideo,
    startable,
  );
}

/// What each tile shows. Recomputed on every status poll, but dependents
/// are only notified when the view actually changes (value equality), so a
/// steady picture costs no widget rebuilds.
final tileProvider = Provider.family<TileView, Source>((ref, source) {
  final keep = ref.watch(settingsProvider.select((s) => s.keepLastFrame));
  return switch (source) {
    Source.dji => djiTile(
      ref.watch(sessionProvider),
      keepLastFrame: keep,
      port: ref.watch(settingsProvider.select((s) => s.receiver.port)),
    ),
    Source.sdr => sdrTile(
      ref.watch(sdrProvider),
      keepLastFrame: keep,
      showReadout: ref.watch(settingsProvider.select((s) => s.showReadout)),
    ),
  };
});

String _ago(int? ms) => ms == null
    ? ''
    : ms >= 10000
    ? '${(ms / 1000).round()} s'
    : '${(ms / 1000).toStringAsFixed(1)} s';

TileView djiTile(SessionView v, {required bool keepLastFrame, required int port}) {
  // A running session keeps the value it started with.
  keepLastFrame = v.keepLastFrame ?? keepLastFrame;
  final s = v.status;
  const badge = 'DJI · Cosmostreamer';
  if (!v.running && v.startError == null) {
    return const TileView(
      source: Source.dji,
      state: TileState.off,
      badge: badge,
      title: 'Not started',
      message: 'Start the DJI source to watch it here',
      startable: true,
    );
  }
  final aspect = s.aspectRatio;
  switch (v.state) {
    case SessionState.error:
      return TileView(
        source: Source.dji,
        state: TileState.error,
        badge: badge,
        title: 'Receiver error',
        message: v.error ?? 'Unknown error.',
        startable: true, // a restart while running (the tile stops, then starts)
      );
    case SessionState.idle:
    case SessionState.waiting:
      return TileView(
        source: Source.dji,
        state: TileState.waiting,
        badge: badge,
        title: 'Waiting for video',
        message: 'Listening on ${s.listenAddress ?? 'UDP port $port'} · no data yet',
      );
    case SessionState.receiving:
      // Data still arrives but no new picture for a moment (the decoder is waiting for a keyframe after an error
      // or a reset). After pictures: keep the last one dimmed, never as live, rather than flash to black.
      if (s.decodedFrames > 0) {
        return TileView(
          source: Source.dji,
          state: TileState.receiving,
          badge: badge,
          title: 'Picture frozen',
          message: 'Data still arriving · waiting for the next keyframe',
          aspect: aspect,
          showVideo: keepLastFrame,
          dimVideo: keepLastFrame,
        );
      }
      return TileView(
        source: Source.dji,
        state: TileState.receiving,
        badge: badge,
        title: 'Receiving data',
        message: 'Waiting for a keyframe · or the stream is not H.264',
        aspect: aspect,
      );
    case SessionState.playing:
      final fps = s.decodedFps;
      return TileView(
        source: Source.dji,
        state: TileState.live,
        badge: badge,
        pillDetail: fps == null ? null : '${fps.round()} fps',
        info: [
          if (s.width != null) '${s.width}×${s.height}',
          s.codec?.toUpperCase().replaceAll('H264', 'H.264') ?? 'H.264',
          if (fps != null) '${fps.round()} fps',
          if (s.hardwareDecoding == true) 'HW decode' else if (s.hardwareDecoding == false) 'SW decode',
        ].join(' · '),
        aspect: aspect,
        showVideo: true,
      );
    case SessionState.interrupted:
      return TileView(
        source: Source.dji,
        state: TileState.lost,
        badge: badge,
        pillDetail: _ago(s.msSinceDatagram),
        title: 'Signal lost',
        message: keepLastFrame
            ? 'Showing last frame from ${_ago(s.msSinceDatagram)} ago · resumes automatically'
            : 'No video for ${_ago(s.msSinceDatagram)} · resumes automatically',
        aspect: aspect,
        showVideo: keepLastFrame,
        dimVideo: keepLastFrame,
      );
  }
}

String _sdrBadge(SdrStatus s) {
  final w = s.radio?.watch;
  if (w == null) return 'Analog / HDZero';
  final c = nearestChannel(w.mhz);
  return '${w.system == VideoSystem.hdzero ? 'HDZero' : 'Analog'} · ${c?.name ?? ''} ${w.mhz.round()}'.replaceAll(
    '  ',
    ' ',
  );
}

List<String> sdrReadout(SdrStatus s) {
  final r = s.radio;
  final w = r?.watch;
  if (r == null || w == null) return const [];
  final sys = w.system == VideoSystem.hdzero ? 'HDZero' : (r.std == null || r.std == '?' ? 'Analog' : r.std!);
  final snr = r.antSnrDb;
  return [
    '${channelLabel(w.mhz)} · $sys',
    if (snr.length >= 2)
      'A ${snr[0].toStringAsFixed(0)}  B ${snr[1].toStringAsFixed(0)} dB'
    else if (snr.length == 1)
      'SNR ${snr[0].toStringAsFixed(0)} dB'
    else
      'Signal ${'▮' * w.bars.clamp(0, 4)}${'▯' * (4 - w.bars.clamp(0, 4))}',
    '${w.fps.toStringAsFixed(w.fps % 1 == 0 ? 0 : 2)} fps${w.latencyMs == null ? '' : ' · ${w.latencyMs!.round()} ms'}',
  ];
}

TileView sdrTile(SdrView v, {required bool keepLastFrame, required bool showReadout}) {
  final s = v.status;
  keepLastFrame = s.keepLastFrame ?? keepLastFrame;
  final badge = _sdrBadge(s);
  if (!v.running) {
    return TileView(
      source: Source.sdr,
      state: v.error != null ? TileState.error : TileState.off,
      badge: 'Analog / HDZero',
      title: v.error != null ? 'Receiver error' : 'Not started',
      message: v.error ?? 'Start the analog / HDZero source to watch it here',
      startable: true,
    );
  }
  switch (s.phase) {
    case SdrPhase.off:
    case SdrPhase.stopped:
    case SdrPhase.opening:
      return const TileView(
        source: Source.sdr,
        state: TileState.opening,
        badge: 'Analog / HDZero',
        title: 'Starting receiver',
        message: 'Opening the USB adapter · about 5 s',
      );
    case SdrPhase.error:
      return TileView(
        source: Source.sdr,
        state: TileState.error,
        badge: 'Analog / HDZero',
        title: 'Receiver error',
        message: s.error ?? 'Unknown error.',
        startable: true,
      );
    case SdrPhase.ready:
      break;
  }
  final r = s.radio;
  if (r != null && r.scanning) {
    final step = r.scanStep, steps = r.scanSteps;
    return TileView(
      source: Source.sdr,
      state: TileState.scanning,
      badge: badge,
      title: 'Scanning',
      message:
          'Looking for analog and HDZero on 5.8 GHz'
          '${step != null && steps != null ? ' · step ${step + 1} of $steps' : ''}'
          '${r.freqHz > 0 ? ' · ${channelLabel(r.freqHz / 1e6)}' : ''}',
      showVideo: keepLastFrame && s.frames > 0,
      dimVideo: true,
      aspect: s.aspectRatio,
    );
  }
  final w = r?.watch;
  if (w == null) {
    return TileView(
      source: Source.sdr,
      state: TileState.waiting,
      badge: badge,
      title: 'No channel',
      message: 'Open Channels (C) to scan, or tune manually',
    );
  }
  final fresh = s.frames > 0 && (s.msSinceFrame ?? 1 << 30) <= 500;
  final readout = showReadout ? sdrReadout(s) : const <String>[];
  if (fresh && w.locked) {
    // The USB link, as Kepyur's app shows it: "unstable" (faults, reopens) is a warning, "fallback" (40 MS/s kept
    // faulting, so it watches at 20) a note.
    final usbBad = w.usb == 'unstable';
    final weak = w.bars <= 1 || usbBad;
    final fps = '${w.fps.toStringAsFixed(w.fps % 1 == 0 ? 0 : 2)} fps';
    return TileView(
      source: Source.sdr,
      state: weak ? TileState.weak : TileState.live,
      badge: badge,
      pillDetail: usbBad
          ? 'USB unstable'
          : weak
          ? null
          : w.usb == 'fallback'
          ? '$fps · USB fallback'
          : fps,
      readout: readout,
      aspect: s.aspectRatio,
      showVideo: true,
    );
  }
  // Just picked and not locked yet (Kepyur's "Tuning"): the decoder needs about a second to lock, which is not a
  // lost signal. No picture until it locks, as in Kepyur: a frame of the previous channel can still arrive just
  // after a retune.
  if (v.tuning) {
    return TileView(
      source: Source.sdr,
      state: TileState.tuning,
      badge: badge,
      pillDetail: channelLabel(w.mhz),
      title: 'Tuning',
      message: 'Tuned to ${channelLabel(w.mhz)} · locking on',
      readout: readout,
    );
  }
  if (s.frames > 0 && v.lockedSinceTune) {
    return TileView(
      source: Source.sdr,
      state: TileState.lost,
      badge: badge,
      pillDetail: _ago(s.msSinceFrame),
      title: 'Signal lost',
      message: keepLastFrame
          ? 'Showing last frame from ${_ago(s.msSinceFrame)} ago · resumes automatically'
          : 'No video for ${_ago(s.msSinceFrame)} · resumes automatically',
      readout: readout,
      aspect: s.aspectRatio,
      showVideo: keepLastFrame,
      dimVideo: keepLastFrame,
    );
  }
  // Never locked since it was picked: no signal yet. No picture (see tuning above).
  return TileView(
    source: Source.sdr,
    state: TileState.waiting,
    badge: badge,
    title: 'Waiting for video',
    message: 'Tuned to ${channelLabel(w.mhz)} · no ${w.system == VideoSystem.hdzero ? 'HDZero' : 'analog'} signal yet',
    readout: readout,
  );
}

// ---------- layout ----------

enum LayoutKind { empty, single, sideBySide, pip }

class LayoutSpec {
  const LayoutSpec(this.kind, {this.main, this.secondary});
  final LayoutKind kind;
  final Source? main;

  /// Side by side: right tile. PiP: inset. Single: other running source (chip).
  final Source? secondary;
}

LayoutSpec computeLayout({
  required bool djiRunning,
  required bool sdrRunning,
  required LayoutMode mode,
  required Source main,
}) {
  if (!djiRunning && !sdrRunning) return const LayoutSpec(LayoutKind.empty);
  if (djiRunning != sdrRunning) return LayoutSpec(LayoutKind.single, main: djiRunning ? Source.dji : Source.sdr);
  return switch (mode) {
    // main on the left; swap (X) exchanges sides
    LayoutMode.sideBySide => LayoutSpec(LayoutKind.sideBySide, main: main, secondary: main.other),
    LayoutMode.pip => LayoutSpec(LayoutKind.pip, main: main, secondary: main.other),
    LayoutMode.single => LayoutSpec(LayoutKind.single, main: main, secondary: main.other),
  };
}
