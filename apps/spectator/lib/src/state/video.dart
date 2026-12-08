// SPDX-License-Identifier: GPL-2.0-or-later
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../video/video_channel.dart';
import 'settings.dart';

final videoChannelProvider = Provider<VideoChannel>((ref) => const VideoChannel());

/// Whether the window is fullscreen (macOS hides the window controls then).
class FullScreenController extends Notifier<bool> {
  @override
  bool build() {
    final video = ref.watch(videoChannelProvider);
    video.onFullScreenChanged((fs) => state = fs);
    video.isFullScreen().then((fs) => state = fs, onError: (_) {});
    return false;
  }
}

final fullScreenProvider = NotifierProvider<FullScreenController, bool>(FullScreenController.new);

/// Flutter texture id of each source's native texture (registered once).
final videoTextureIdProvider = FutureProvider.family<int, Source>(
  (ref, source) => ref.watch(videoChannelProvider).createTexture(source.slot),
);
