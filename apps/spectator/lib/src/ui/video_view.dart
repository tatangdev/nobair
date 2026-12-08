// SPDX-License-Identifier: GPL-2.0-or-later
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../receiver/models.dart';
import '../state/session.dart';
import '../state/settings.dart';
import '../state/video.dart';
import 'status_text.dart';

/// Black viewport with the live texture at the stream's aspect ratio.
/// The texture is only shown while live, so a frozen last frame is never
/// presented as current video.
class VideoView extends ConsumerWidget {
  const VideoView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider);
    final port = ref.watch(settingsProvider.select((s) => s.receiver.port));
    final textureId = ref.watch(videoTextureIdProvider).value;
    final live = session.state == SessionState.playing;
    final aspect = session.status.aspectRatio ?? 16 / 9;
    final message = overlayMessage(session, port);

    return ColoredBox(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (live && textureId != null)
            Center(
              child: AspectRatio(
                aspectRatio: aspect,
                child: Texture(
                  key: const ValueKey('video-texture'),
                  textureId: textureId,
                  filterQuality: FilterQuality.medium,
                ),
              ),
            ),
          if (message != null)
            Center(
              child: _Message(
                title: message.title,
                detail: message.detail,
                alert:
                    session.state == SessionState.interrupted ||
                    session.state == SessionState.error,
              ),
            ),
        ],
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.title, required this.detail, required this.alert});
  final String title;
  final String detail;
  final bool alert;

  @override
  Widget build(BuildContext context) {
    final color = alert ? const Color(0xFFFF6B5B) : Colors.white;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 640),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              title,
              key: const ValueKey('overlay-title'),
              textAlign: TextAlign.center,
              style: TextStyle(color: color, fontSize: 40, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 12),
            Text(
              detail,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70, fontSize: 18, height: 1.4),
            ),
          ],
        ),
      ),
    );
  }
}
