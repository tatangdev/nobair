// SPDX-License-Identifier: GPL-2.0-or-later
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../video/video_channel.dart';

final videoChannelProvider = Provider<VideoChannel>((ref) => const VideoChannel());

/// Flutter texture id of the native video texture (registered once).
final videoTextureIdProvider = FutureProvider<int>(
  (ref) => ref.watch(videoChannelProvider).createTexture(),
);
