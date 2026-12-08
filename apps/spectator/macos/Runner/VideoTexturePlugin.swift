// SPDX-License-Identifier: GPL-2.0-or-later
import Cocoa
import CoreVideo
import FlutterMacOS

/// Bridges decoded pictures from the Rust core to a Flutter external texture.
///
/// Hot path, per picture:
///   decode thread: Presenter.publish -> frameAvailable() -> textureFrameAvailable
///   raster thread: copyPixelBuffer -> fpv_texture_take_latest (+1 CVPixelBuffer)
/// Flutter wraps the IOSurface-backed NV12 buffer with CVMetalTextureCache
/// (no CPU copy) and releases it after use. Only the newest picture is ever
/// handed over; stale ones are dropped in Rust.
final class RustVideoTexture: NSObject, FlutterTexture {
  func copyPixelBuffer() -> Unmanaged<CVPixelBuffer>? {
    guard let raw = fpv_texture_take_latest() else { return nil }
    // Already retained once by Rust; ownership passes to Flutter.
    return Unmanaged<CVPixelBuffer>.fromOpaque(raw)
  }
}

/// Method channel "fpv_spectator/video":
///   createTexture -> Int (texture id; one per app, reused across sessions)
///   toggleFullScreen, isFullScreen -> Bool
final class VideoTexturePlugin: NSObject, FlutterPlugin {
  private let registry: FlutterTextureRegistry
  private let texture = RustVideoTexture()
  private var textureId: Int64?
  private weak var window: NSWindow?

  init(registry: FlutterTextureRegistry, window: NSWindow?) {
    self.registry = registry
    self.window = window
  }

  static func register(with registrar: FlutterPluginRegistrar) {}

  static func register(with registrar: FlutterPluginRegistrar, window: NSWindow?) {
    let channel = FlutterMethodChannel(
      name: "fpv_spectator/video", binaryMessenger: registrar.messenger)
    let plugin = VideoTexturePlugin(registry: registrar.textures, window: window)
    registrar.addMethodCallDelegate(plugin, channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "createTexture":
      result(NSNumber(value: ensureTexture()))
    case "toggleFullScreen":
      window?.toggleFullScreen(nil)
      result(nil)
    case "isFullScreen":
      result(window?.styleMask.contains(.fullScreen) ?? false)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func ensureTexture() -> Int64 {
    if let id = textureId { return id }
    let id = registry.register(texture)
    textureId = id
    // The plugin lives as long as the window; pass it unretained.
    let user = Unmanaged.passUnretained(self).toOpaque()
    fpv_texture_set_frame_callback({ user in
      guard let user else { return }
      let me = Unmanaged<VideoTexturePlugin>.fromOpaque(user).takeUnretainedValue()
      // FlutterTextureRegistry.textureFrameAvailable is thread-safe.
      if let id = me.textureId { me.registry.textureFrameAvailable(id) }
    }, user)
    return id
  }

  deinit {
    fpv_texture_set_frame_callback(nil, nil)
    if let id = textureId { registry.unregisterTexture(id) }
  }
}
