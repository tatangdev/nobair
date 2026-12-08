// SPDX-License-Identifier: GPL-2.0-or-later
import '../receiver/models.dart';
import '../state/session.dart';

/// Short label for the status chip.
String statusLabel(SessionView v) => switch (v.state) {
  SessionState.idle => 'Stopped',
  SessionState.waiting => 'Waiting for data',
  SessionState.receiving => 'Receiving, no picture yet',
  SessionState.playing => 'Live',
  SessionState.interrupted => 'Signal lost',
  SessionState.error => 'Error',
};

/// Large message shown over the viewport whenever video is not live.
/// Null when playing.
({String title, String detail})? overlayMessage(SessionView v, int port) {
  final listen = v.status.listenAddress ?? 'UDP port $port';
  return switch (v.state) {
    SessionState.playing => null,
    SessionState.idle => (
      title: 'Not receiving',
      detail: 'Press Start (Space) to listen for raw H.264 on UDP port $port.',
    ),
    SessionState.waiting => (
      title: 'Waiting for video',
      detail:
          'Listening on $listen. No data has arrived yet. '
          'Check that the streamer sends to this computer and port.',
    ),
    SessionState.receiving => (
      title: 'Receiving data',
      detail:
          'Data is arriving on $listen but no picture has been decoded yet. '
          'Waiting for a keyframe, or the stream is not H.264.',
    ),
    SessionState.interrupted => (
      title: 'Signal lost',
      detail:
          'No data for ${v.status.msSinceDatagram == null ? 'a while' : '${(v.status.msSinceDatagram! / 1000).toStringAsFixed(1)} s'}. '
          'Video resumes automatically when the stream returns.',
    ),
    SessionState.error => (title: 'Receiver error', detail: v.error ?? 'Unknown error.'),
  };
}
