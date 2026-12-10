// SPDX-License-Identifier: GPL-2.0-or-later
import 'package:flutter_test/flutter_test.dart';
import 'package:fpv_spectator/src/receiver/models.dart';
import 'package:fpv_spectator/src/sdr/sdr_models.dart';
import 'package:fpv_spectator/src/state/sdr_session.dart';
import 'package:fpv_spectator/src/state/session.dart';
import 'package:fpv_spectator/src/state/settings.dart';
import 'package:fpv_spectator/src/state/tiles.dart';

import 'fakes.dart';

void main() {
  group('DJI tile', () {
    test('bound socket is waiting, not live', () {
      final t = djiTile(
        const SessionView(running: true, status: SessionStatus(state: SessionState.waiting)),
        keepLastFrame: true,
        port: 3000,
      );
      expect(t.state, TileState.waiting);
      expect(t.showVideo, isFalse);
    });

    test('signal loss: last frame dimmed when kept, hidden otherwise; never live', () {
      const v = SessionView(
        running: true,
        status: SessionStatus(state: SessionState.interrupted, msSinceDatagram: 2400),
      );
      final kept = djiTile(v, keepLastFrame: true, port: 3000);
      expect(kept.state, TileState.lost);
      expect(kept.showVideo && kept.dimVideo, isTrue);
      expect(kept.message, contains('last frame from 2.4 s'));
      final hidden = djiTile(v, keepLastFrame: false, port: 3000);
      expect(hidden.showVideo, isFalse);
    });

    test('live shows info line', () {
      final t = djiTile(
        const SessionView(
          running: true,
          status: SessionStatus(
            state: SessionState.playing,
            width: 1920,
            height: 1080,
            decodedFps: 59.8,
            hardwareDecoding: true,
            codec: 'h264',
          ),
        ),
        keepLastFrame: true,
        port: 3000,
      );
      expect(t.state, TileState.live);
      expect(t.info, '1920×1080 · H.264 · 60 fps · HW decode');
    });
  });

  group('analog / HDZero tile', () {
    test('not running is off and startable', () {
      final t = sdrTile(const SdrView(), keepLastFrame: true, showReadout: true);
      expect(t.state, TileState.off);
      expect(t.startable, isTrue);
    });

    test('opening, then error with message', () {
      expect(
        sdrTile(
          const SdrView(running: true, status: SdrStatus(phase: SdrPhase.opening)),
          keepLastFrame: true,
          showReadout: true,
        ).state,
        TileState.opening,
      );
      final e = sdrTile(
        const SdrView(
          running: true,
          status: SdrStatus(phase: SdrPhase.error, error: 'No supported USB Wi-Fi adapter found.'),
        ),
        keepLastFrame: true,
        showReadout: true,
      );
      expect(e.state, TileState.error);
      expect(e.message, contains('adapter'));
    });

    test('a DJI error while running offers a restart', () {
      final t = djiTile(
        const SessionView(running: true, status: SessionStatus(state: SessionState.error)),
        keepLastFrame: true,
        port: 3000,
      );
      expect(t.state, TileState.error);
      expect(t.startable, isTrue);
    });

    test('DJI pictures stopping while data arrives keeps the last one dimmed, not live', () {
      final t = djiTile(
        const SessionView(running: true, status: SessionStatus(state: SessionState.receiving, decodedFrames: 600)),
        keepLastFrame: true,
        port: 3000,
      );
      expect(t.state, TileState.receiving);
      expect(t.title, 'Picture frozen');
      expect(t.showVideo && t.dimVideo, isTrue);
    });

    test('live with readout lines', () {
      final t = sdrTile(SdrView(running: true, status: sdrLive()), keepLastFrame: true, showReadout: true);
      expect(t.state, TileState.live);
      expect(t.badge, 'Analog · R4 5769');
      expect(t.readout, ['R4 · 5769 MHz · NTSC', 'A 12  B 9 dB', '59.94 fps · 8 ms']);
    });

    test('weak signal at one bar', () {
      expect(
        sdrTile(SdrView(running: true, status: sdrLive(bars: 1)), keepLastFrame: true, showReadout: true).state,
        TileState.weak,
      );
    });

    test('stale frames mean signal lost, last frame dimmed', () {
      final t = sdrTile(
        SdrView(running: true, status: sdrLive(ms: 2400), lockedSinceTune: true),
        keepLastFrame: true,
        showReadout: true,
      );
      expect(t.state, TileState.lost);
      expect(t.dimVideo, isTrue);
      expect(t.title, 'Signal lost');
    });

    test('while tuning, frames before the lock show tuning, not a warning or an old picture', () {
      final t = sdrTile(
        SdrView(running: true, status: sdrLive(locked: false), tuning: true),
        keepLastFrame: true,
        showReadout: true,
      );
      expect(t.state, TileState.tuning);
      expect(t.title, 'Tuning');
      expect(t.showVideo, isFalse, reason: 'a frame of the previous channel can arrive just after a retune');
    });

    test('while tuning with no frames yet, says tuning, not no signal', () {
      final t = sdrTile(
        SdrView(running: true, status: sdrLive(locked: false, frames: 0, ms: 0), tuning: true),
        keepLastFrame: true,
        showReadout: true,
      );
      expect(t.state, TileState.tuning);
      expect(t.title, 'Tuning');
      expect(t.message, contains('R4'));
    });

    test('never locked since the tune is waiting, not signal lost', () {
      final t = sdrTile(
        SdrView(running: true, status: sdrLive(locked: false, ms: 2400)),
        keepLastFrame: true,
        showReadout: true,
      );
      expect(t.state, TileState.waiting);
      expect(t.title, 'Waiting for video');
      expect(t.showVideo, isFalse);
    });

    test('an unstable USB link is a warning, a fallback a note', () {
      final bad = sdrTile(
        SdrView(running: true, status: sdrLive(usb: 'unstable')),
        keepLastFrame: true,
        showReadout: false,
      );
      expect(bad.state, TileState.weak);
      expect(bad.pillDetail, 'USB unstable');
      final fb = sdrTile(
        SdrView(running: true, status: sdrLive(usb: 'fallback')),
        keepLastFrame: true,
        showReadout: false,
      );
      expect(fb.state, TileState.live);
      expect(fb.pillDetail, contains('USB fallback'));
    });

    test('readout can be hidden', () {
      expect(
        sdrTile(SdrView(running: true, status: sdrLive()), keepLastFrame: true, showReadout: false).readout,
        isEmpty,
      );
    });
  });

  group('layout', () {
    test('nothing running is empty', () {
      expect(
        computeLayout(djiRunning: false, sdrRunning: false, mode: LayoutMode.sideBySide, main: Source.dji).kind,
        LayoutKind.empty,
      );
    });
    test('one source is single, whatever the mode', () {
      final l = computeLayout(djiRunning: false, sdrRunning: true, mode: LayoutMode.pip, main: Source.dji);
      expect(l.kind, LayoutKind.single);
      expect(l.main, Source.sdr);
    });
    test('two sources follow the mode; side by side puts the main source left', () {
      final s = computeLayout(djiRunning: true, sdrRunning: true, mode: LayoutMode.sideBySide, main: Source.sdr);
      expect((s.kind, s.main, s.secondary), (LayoutKind.sideBySide, Source.sdr, Source.dji));
      final p = computeLayout(djiRunning: true, sdrRunning: true, mode: LayoutMode.pip, main: Source.sdr);
      expect((p.kind, p.main, p.secondary), (LayoutKind.pip, Source.sdr, Source.dji));
    });
  });
}
