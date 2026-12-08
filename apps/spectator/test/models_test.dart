// SPDX-License-Identifier: GPL-2.0-or-later
import 'package:flutter_test/flutter_test.dart';
import 'package:fpv_spectator/src/receiver/models.dart';
import 'package:fpv_spectator/src/sdr/channels.dart';
import 'package:fpv_spectator/src/sdr/sdr_models.dart';
import 'package:fpv_spectator/src/state/settings.dart';

void main() {
  test('parses DJI status JSON, keeping unavailable metrics null', () {
    final s = SessionStatus.fromJson({
      'state': 'playing',
      'width': 1920,
      'height': 1080,
      'hardware_decoding': true,
      'datagrams': 10,
      'decoded_fps': 59.9,
      'rendered_fps': null,
      'reshown_frames': 7,
      'empty_display_frames': 2,
      'pixel_format': 'BGRA',
    });
    expect(s.state, SessionState.playing);
    expect(s.aspectRatio, closeTo(16 / 9, 1e-9));
    expect(s.renderedFps, isNull);
    expect(s.reshownFrames, 7);
    expect(s.emptyDisplayFrames, 2);
    expect(s.pixelFormat, 'BGRA');
  });

  test('parses analog/HDZero session JSON incl. Kepyur radio status', () {
    final s = SdrStatus.fromJson({
      'phase': 'ready',
      'frames': 12,
      'ms_since_frame': 5,
      'width': 960,
      'height': 720,
      'kind': 'hdz',
      'rendered_fps': 59.5,
      'radio': {
        'mode': 'scan',
        'scan_step': 16,
        'scan_steps': 37,
        'freq_hz': 5832e6,
        'pilots': [
          {'kind': 'hdz', 'mhz': 5695.0, 'name': 'R2', 'std': '', 'bars': 4, 'evm': -20, 'age_s': 1},
          {'kind': 'analog', 'mhz': 5769.0, 'name': 'R4', 'std': 'NTSC', 'bars': 3, 'snr': 11, 'age_s': 0},
        ],
      },
    });
    expect(s.phase, SdrPhase.ready);
    expect(s.system, VideoSystem.hdzero);
    expect(s.renderedFps, 59.5);
    expect(s.aspectRatio, closeTo(4 / 3, 1e-9));
    expect(s.radio!.scanning, isTrue);
    expect(s.radio!.pilots, hasLength(2));
    expect(s.radio!.pilots.first.systemLabel, 'HDZero');
    expect(s.radio!.pilots.last.systemLabel, 'NTSC');
    expect(s.radio!.pilots.last.label, 'R4 · 5769 MHz');
  });

  test('unknown or missing values degrade safely', () {
    expect(SdrStatus.fromJson({'phase': 'bogus'}).phase, SdrPhase.off);
    expect(SdrStatus.fromJson({'phase': 'ready', 'radio': null}).radio, isNull);
    expect(SessionStatus.fromJson({'state': 'bogus'}).state, SessionState.error);
  });

  test('channel table matches Kepyur grid', () {
    expect(allChannels, hasLength(40));
    expect(band('R').map((c) => c.mhz), [5658, 5695, 5732, 5769, 5806, 5843, 5880, 5917]);
    expect(nearestChannel(5769.4)!.name, 'R4');
    expect(nearestChannel(5500), isNull);
    expect(channelLabel(5695), 'R2 · 5695 MHz');
    final hdz = allChannels.where((c) => c.supports(VideoSystem.hdzero)).map((c) => c.name).toSet();
    expect(hdz, {'R1', 'R2', 'R3', 'R4', 'R5', 'R6', 'R7', 'R8', 'F2', 'F4'});
  });

  test('ChannelRef equality and json round trip', () {
    const a = ChannelRef(5769, VideoSystem.analog);
    expect(a == const ChannelRef(5769.2, VideoSystem.analog), isTrue);
    expect(a == const ChannelRef(5769, VideoSystem.hdzero), isFalse);
    expect(ChannelRef.fromJson(a.toJson()), a);
  });

  test('field validation', () {
    expect(validatePort('3000'), isNull);
    expect(validatePort('0'), isNotNull);
    expect(validateOptionalIp(''), isNull);
    expect(validateOptionalIp('192.168.77.1'), isNull);
    expect(validateOptionalIp('cosmostreamer.local'), isNotNull);
  });
}
