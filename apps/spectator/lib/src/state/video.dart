// SPDX-License-Identifier: GPL-2.0-or-later
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../video/video_channel.dart';
import 'settings.dart';

final videoChannelProvider = Provider<VideoChannel>((ref) => const VideoChannel());

/// Flutter texture id of each source's native texture (registered once).
final videoTextureIdProvider = FutureProvider.family<int, Source>(
  (ref, source) => ref.watch(videoChannelProvider).createTexture(source.slot),
);
