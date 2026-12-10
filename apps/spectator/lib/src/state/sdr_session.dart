// SPDX-License-Identifier: GPL-2.0-or-later
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/native.dart';
import '../sdr/channel_step.dart' show channelOf;
import '../sdr/channels.dart' show FpvChannel, channelNamed;
import '../sdr/sdr_backend.dart';
import '../sdr/sdr_models.dart';
import 'session.dart' show statusPollInterval;
import 'settings.dart';

final sdrBackendProvider = Provider<SdrBackend>((ref) => FfiSdrBackend());

/// The current time; overridden in tests.
final sdrClockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

/// How long an unlocked channel counts as still tuning after it was picked (Kepyur's TUNING_MS,
/// web/app/src/lib/signal.js): the decoder needs about a second to lock, and that is not a lost signal.
const sdrTuningGrace = Duration(seconds: 2);

class SdrView {
  const SdrView({
    this.running = false,
    this.status = SdrStatus.off,
    this.error,
    this.tuning = false,
    this.lockedSinceTune = false,
    this.picked,
  });
  final bool running;
  final SdrStatus status;

  /// Start or command failure (in addition to status.error from the core).
  final String? error;

  /// A channel was picked less than [sdrTuningGrace] ago and is not locked yet.
  final bool tuning;

  /// The watched channel has locked at least once since it was picked: losing the lock now is a lost signal,
  /// not one that never came.
  final bool lockedSinceTune;

  /// The named channel last picked (Tune grid, band button, ‹ ›). Frequency alone cannot tell R7 from F8
  /// (both 5880 MHz); see channelOf.
  final FpvChannel? picked;

  SdrView copyWith({
    bool? running,
    SdrStatus? status,
    String? error,
    bool clearError = false,
    bool? tuning,
    bool? lockedSinceTune,
    FpvChannel? picked,
    bool clearPicked = false,
  }) => SdrView(
    running: running ?? this.running,
    status: status ?? this.status,
    error: clearError ? null : (error ?? this.error),
    tuning: tuning ?? this.tuning,
    lockedSinceTune: lockedSinceTune ?? this.lockedSinceTune,
    picked: clearPicked ? null : (picked ?? this.picked),
  );
}

/// Analog session (Kepyur radio). Polled like the DJI session.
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
    _watched = null;
    _tunedAt = null;
    state = SdrView(running: true, status: _b.status(), picked: _named(s.lastChannel));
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

  /// Kepyur takes a scan or watch at once (its status reports the new mode right away), so the status is read
  /// again straight after one: a second click before the next poll must step from the channel just picked, and
  /// picking the previous channel again must not be mistaken for the one already on screen.
  void _sync() => state = state.copyWith(status: _b.status());

  void scan() {
    _run(_b.scan);
    if (state.error == null) _sync();
  }

  void stopScan() {
    _run(_b.stopScan);
    if (state.error == null) _sync();
  }

  /// Tune to [c]; [channel]: which named channel it is, when the user picked one by name.
  void watch(ChannelRef c, {FpvChannel? channel}) {
    // Picking the channel already on screen (within sameChannelMhz: a scan tunes to the carrier it measured,
    // 5917.69 for R8, say, which the nominal frequency would only make worse) does nothing: a watch always
    // restarts Kepyur's decoder, which would blank the picture while it locks again.
    final w = state.status.radio?.watch;
    if (w != null && (w.mhz - c.mhz).abs() < sameChannelMhz) {
      state = state.copyWith(clearError: true, picked: channel);
      return;
    }
    _run(() => _b.watch(c));
    if (state.error != null) return;
    state = state.copyWith(picked: channel, clearPicked: channel == null);
    _sync();
    _retuned();
  }

  void _retuned() {
    _tunedAt = ref.read(sdrClockProvider)();
    _watched = null;
    state = state.copyWith(tuning: true, lockedSinceTune: false);
  }

  // The channel the status last reported (null: none) and when it was picked.
  double? _watched;
  DateTime? _tunedAt;

  /// Settings changed while the adapter was still opening; applied once it
  /// is ready.
  bool _pendingConfig = false;

  void configure(SdrSettings s) {
    ref.read(settingsProvider.notifier).setSdr(s);
    if (!state.running) return;
    if (state.status.phase == SdrPhase.ready) {
      _apply(s);
    } else {
      _pendingConfig = true;
    }
  }

  /// Diversity and the colour filter take effect when Kepyur builds the decoder, which a watch does: watch the
  /// channel on screen again, as Kepyur's own app does after either change (web/app/src/lib/app.svelte.js
  /// setPref). A scan in progress picks them up when it starts watching.
  void _apply(SdrSettings s) {
    _run(() => _b.configure(s));
    if (state.error != null) return;
    final w = state.status.radio?.watch;
    if (w == null) return;
    _run(() => _b.watch(ChannelRef(w.mhz)));
    if (state.error != null) return;
    _sync();
    _retuned();
  }

  void refresh() {
    if (!state.running) return;
    final st = _b.status();
    final (tuning, lockedSinceTune) = _tuneState(st.radio?.watch);
    state = state.copyWith(status: st, tuning: tuning, lockedSinceTune: lockedSinceTune);
    if (_pendingConfig && st.phase == SdrPhase.ready) {
      _pendingConfig = false;
      _apply(ref.read(settingsProvider).sdr);
    }
    // Remember a channel once it shows video, with its name (R7 and F8 are both 5880 MHz).
    final w = st.radio?.watch;
    if (w != null && w.locked && st.frames > 0 && (st.msSinceFrame ?? 1 << 30) < 1000) {
      ref
          .read(settingsProvider.notifier)
          .rememberChannel(ChannelRef(w.mhz, name: channelOf(w, picked: state.picked)?.name));
    }
  }

  /// The named channel [c] was saved as (null: none or unknown).
  static FpvChannel? _named(ChannelRef? c) {
    final x = channelNamed(c?.name);
    return x != null && (x.mhz - c!.mhz).abs() < sameChannelMhz ? x : null;
  }

  (bool, bool) _tuneState(WatchInfo? w) {
    final now = ref.read(sdrClockProvider)();
    if (w == null) {
      // scanning or idle: the next channel shown is a new tune
      _watched = null;
      _tunedAt = null;
      return (false, false);
    }
    var lockedSinceTune = state.lockedSinceTune;
    final key = w.mhz;
    if (key != _watched) {
      // a channel the status has not shown before, picked by a scan or at start (a tune from watch() has
      // already set _tunedAt and cleared _watched)
      if (_watched != null || _tunedAt == null) {
        _tunedAt = now;
        lockedSinceTune = false;
      }
      _watched = key;
    }
    if (w.locked) lockedSinceTune = true;
    final tunedAt = _tunedAt;
    final tuning = !w.locked && tunedAt != null && now.difference(tunedAt) < sdrTuningGrace;
    return (tuning, lockedSinceTune);
  }
}

final sdrProvider = NotifierProvider<SdrController, SdrView>(SdrController.new);
