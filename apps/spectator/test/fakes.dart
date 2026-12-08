// SPDX-License-Identifier: GPL-2.0-or-later
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:fpv_spectator/src/receiver/models.dart';
import 'package:fpv_spectator/src/receiver/receiver_backend.dart';
import 'package:fpv_spectator/src/state/session.dart';
import 'package:fpv_spectator/src/state/settings.dart';
import 'package:fpv_spectator/src/state/video.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeBackend implements ReceiverBackend {
  ReceiverSettings? started;
  int stops = 0;
  String? failWith;
  SessionStatus next = const SessionStatus(
    state: SessionState.waiting,
    listenAddress: '0.0.0.0:3000',
  );

  @override
  void start(ReceiverSettings settings) {
    if (failWith != null) throw ReceiverException(failWith!);
    started = settings;
  }

  @override
  void stop() {
    stops++;
    started = null;
  }

  @override
  SessionStatus status() => started == null ? SessionStatus.idle : next;
}

Future<List<Override>> testOverrides(
  FakeBackend backend, {
  Map<String, Object> prefs = const {},
}) async {
  SharedPreferences.setMockInitialValues(prefs);
  final p = await SharedPreferences.getInstance();
  return [
    sharedPreferencesProvider.overrideWithValue(p),
    receiverBackendProvider.overrideWithValue(backend),
    videoTextureIdProvider.overrideWith((ref) async => 7),
  ];
}
