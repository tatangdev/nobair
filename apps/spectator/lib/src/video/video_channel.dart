// SPDX-License-Identifier: GPL-2.0-or-later
import 'package:flutter/services.dart';

/// Platform side of the video viewport (macos/Runner/VideoTexturePlugin.swift).
/// Only a texture id crosses this channel; pictures go Rust -> Flutter
/// engine directly.
class VideoChannel {
  const VideoChannel();
  static const _channel = MethodChannel('fpv_spectator/video');

  Future<int> createTexture() async => (await _channel.invokeMethod<int>('createTexture'))!;
  Future<void> toggleFullScreen() => _channel.invokeMethod<void>('toggleFullScreen');
  Future<bool> isFullScreen() async => (await _channel.invokeMethod<bool>('isFullScreen')) ?? false;
}
