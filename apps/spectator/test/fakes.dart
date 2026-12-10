// SPDX-License-Identifier: GPL-2.0-or-later
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:fpv_spectator/src/core/native.dart';
import 'package:fpv_spectator/src/receiver/models.dart';
import 'package:fpv_spectator/src/receiver/receiver_backend.dart';
import 'package:fpv_spectator/src/sdr/channels.dart' show nearestChannel;
import 'package:fpv_spectator/src/sdr/sdr_backend.dart';
import 'package:fpv_spectator/src/sdr/sdr_models.dart';
import 'package:fpv_spectator/src/state/sdr_session.dart';
import 'package:fpv_spectator/src/state/session.dart';
import 'package:fpv_spectator/src/state/settings.dart';
import 'package:fpv_spectator/src/state/video.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeBackend implements ReceiverBackend {
  ReceiverSettings? started;
  bool? keepLast;
  int stops = 0;
  String? failWith;
  SessionStatus next = const SessionStatus(state: SessionState.waiting, listenAddress: '0.0.0.0:3000');

  @override
  void start(ReceiverSettings settings, {required bool keepLastFrame}) {
    if (failWith != null) throw NativeException(failWith!);
    started = settings;
    keepLast = keepLastFrame;
  }

  @override
  void stop() {
    stops++;
    started = null;
  }

  @override
  SessionStatus status() => started == null ? SessionStatus.idle : next;
}

class FakeSdr implements SdrBackend {
  bool running = false;
  ChannelRef? startWatch;
  final List<String> calls = [];
  String? failWith;

  /// Fail the next scan/watch/configure with this message.
  String? failNext;
  SdrStatus next = const SdrStatus(phase: SdrPhase.opening);

  @override
  void start(SdrSettings settings, {ChannelRef? watch, required bool keepLastFrame}) {
    if (failWith != null) throw NativeException(failWith!);
    running = true;
    startWatch = watch;
    calls.add('start');
  }

  @override
  void stop() {
    running = false;
    calls.add('stop');
  }

  @override
  void scan() {
    final f = failNext;
    if (f != null) {
      failNext = null;
      throw NativeException(f);
    }
    calls.add('scan');
  }

  @override
  void stopScan() => calls.add('stopScan');
  @override
  void watch(ChannelRef channel) {
    final f = failNext;
    if (f != null) {
      failNext = null;
      throw NativeException(f);
    }
    calls.add('watch:${channel.mhz.round()}');
    // Kepyur reports the new channel at once, not locked yet
    if (next.radio?.watch != null) {
      next = sdrLive(locked: false, mhz: channel.mhz, name: nearestChannel(channel.mhz)?.name ?? '');
    }
  }

  @override
  void configure(SdrSettings settings) => calls.add('configure:${settings.diversity.name}');
  @override
  SdrStatus status() => running ? next : SdrStatus.off;
}

Future<List<Override>> testOverrides(FakeBackend dji, {FakeSdr? sdr, Map<String, Object> prefs = const {}}) async {
  SharedPreferences.setMockInitialValues(prefs);
  final p = await SharedPreferences.getInstance();
  return [
    sharedPreferencesProvider.overrideWithValue(p),
    receiverBackendProvider.overrideWithValue(dji),
    sdrBackendProvider.overrideWithValue(sdr ?? FakeSdr()),
    videoTextureIdProvider.overrideWith((ref, source) async => 7 + source.index),
  ];
}

/// A ready radio watching R4 5769 analog with fresh frames.
SdrStatus sdrLive({
  bool locked = true,
  int ms = 20,
  int bars = 4,
  int frames = 300,
  double mhz = 5769.0,
  String name = 'R4',
  String usb = 'ok',
  List<Map<String, Object?>> pilots = const [],
}) => SdrStatus.fromJson({
  'phase': 'ready',
  'frames': frames,
  'fps': 59.9,
  'ms_since_frame': ms,
  'width': 720,
  'height': 484,
  'kind': 'analog',
  'radio': {
    'open': true,
    'usb3': true,
    'chip': 'RTL8812BU',
    'mode': 'watch',
    'freq_hz': mhz * 1e6,
    'watch': {
      'kind': 'analog',
      'mhz': mhz,
      'name': name,
      'locked': locked,
      'fps': 59.94,
      'bars': bars,
      'latency_ms': 8.1,
      'usb': usb,
    },
    'video': {'std': 'NTSC', 'locked': locked},
    'ant_snr_db': [12.0, 9.0],
    'pilots': pilots,
  },
});
