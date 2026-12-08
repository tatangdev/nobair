// SPDX-License-Identifier: GPL-2.0-or-later
import 'package:flutter/services.dart';

/// Platform side of the video tiles (macos/Runner/VideoTexturePlugin.swift).
/// Only texture ids cross this channel; pictures go Rust -> Flutter engine.
class VideoChannel {
  const VideoChannel();
  static const _channel = MethodChannel('fpv_spectator/video');

  Future<int> createTexture(int source) async => (await _channel.invokeMethod<int>('createTexture', source))!;
  Future<void> toggleFullScreen() => _channel.invokeMethod<void>('toggleFullScreen');
  Future<void> startWindowDrag() => _channel.invokeMethod<void>('startWindowDrag');
  Future<void> zoomWindow() => _channel.invokeMethod<void>('zoomWindow');
  Future<bool> isFullScreen() async => (await _channel.invokeMethod<bool>('isFullScreen')) ?? false;

  /// The window is entering (true) or leaving (false) fullscreen. Sent by the
  /// macOS runner at the start of the transition, so the toolbar can follow.
  void onFullScreenChanged(void Function(bool fullScreen) listener) {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'fullScreenChanged' && call.arguments is bool) listener(call.arguments as bool);
    });
  }
}
