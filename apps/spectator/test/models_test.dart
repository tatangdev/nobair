// SPDX-License-Identifier: GPL-2.0-or-later
import 'package:flutter_test/flutter_test.dart';
import 'package:fpv_spectator/src/receiver/models.dart';
import 'package:fpv_spectator/src/state/settings.dart';

void main() {
  test('parses core status JSON, keeping unavailable metrics null', () {
    final s = SessionStatus.fromJson({
      'state': 'playing',
      'error': null,
      'width': 1920,
      'height': 1080,
      'hardware_decoding': true,
      'datagrams': 10,
      'bitrate_bps': 2.5e7,
      'decoded_fps': 59.9,
      'rendered_fps': null,
      'ms_since_frame': 4,
    });
    expect(s.state, SessionState.playing);
    expect(s.aspectRatio, closeTo(16 / 9, 1e-9));
    expect(s.hardwareDecoding, isTrue);
    expect(s.renderedFps, isNull);
    expect(s.datagrams, 10);
  });

  test('unknown state is treated as error', () {
    expect(SessionStatus.fromJson({'state': 'bogus'}).state, SessionState.error);
  });

  test('port validation', () {
    expect(validatePort('3000'), isNull);
    expect(validatePort('0'), isNotNull);
    expect(validatePort('65536'), isNotNull);
    expect(validatePort('abc'), isNotNull);
  });

  test('optional IP validation', () {
    expect(validateOptionalIp(''), isNull);
    expect(validateOptionalIp('192.168.77.2'), isNull);
    expect(validateOptionalIp('::1'), isNull);
    expect(validateOptionalIp('cosmostreamer.local'), isNotNull);
  });
}
