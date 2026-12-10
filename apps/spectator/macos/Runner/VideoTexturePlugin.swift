// SPDX-License-Identifier: GPL-2.0-or-later
import Cocoa
import CoreVideo
import FlutterMacOS

/// Bridges decoded pictures from the Rust core to Flutter external textures,
/// one per source (0 = DJI, 1 = analog/HDZero).
///
/// Hot path, per picture:
///   decode thread: Presenter.publish -> frame callback -> (main) textureFrameAvailable
///   raster thread: copyPixelBuffer -> fpv_texture_take_latest (+1 CVPixelBuffer)
/// Flutter wraps the IOSurface-backed buffer (NV12 for DJI, BGRA for analog)
/// with CVMetalTextureCache (no CPU copy) and releases it after use.
final class RustVideoTexture: NSObject, FlutterTexture {
  let source: Int32
  init(source: Int32) { self.source = source }

  func copyPixelBuffer() -> Unmanaged<CVPixelBuffer>? {
    guard let raw = fpv_texture_take_latest(source) else { return nil }
    // Already retained once by Rust; ownership passes to Flutter.
    return Unmanaged<CVPixelBuffer>.fromOpaque(raw)
  }
}

/// Per-source registration kept alive while the window lives.
private final class TextureSlot {
  let texture: RustVideoTexture
  let id: Int64
  unowned let registry: FlutterTextureRegistry
  init(texture: RustVideoTexture, id: Int64, registry: FlutterTextureRegistry) {
    self.texture = texture
    self.id = id
    self.registry = registry
  }

  // At most one textureFrameAvailable waits on the main queue per texture.
  // copyPixelBuffer always takes the newest picture, so extra notifications
  // queued while the main thread is busy (window drag, Dart builds) would
  // only add redundant work.
  private let lock = NSLock()
  private var pending = false

  /// Decode thread: true when the caller should schedule a notification.
  func markPending() -> Bool {
    lock.lock()
    defer { lock.unlock() }
    if pending { return false }
    pending = true
    return true
  }

  /// Main thread: clear first, so a picture published while notifying
  /// schedules its own notification and is never missed.
  func notify() {
    lock.lock()
    pending = false
    lock.unlock()
    registry.textureFrameAvailable(id)
  }
}

/// Method channel "fpv_spectator/video":
///   createTexture(source: Int) -> Int (texture id; one per source, reused)
///   toggleFullScreen, isFullScreen -> Bool
final class VideoTexturePlugin: NSObject, FlutterPlugin {
  private let registry: FlutterTextureRegistry
  private var slots: [Int32: TextureSlot] = [:]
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
    plugin.observeFullScreen(channel: channel)
  }

  private var observers: [NSObjectProtocol] = []

  /// Tell Flutter when fullscreen starts or ends (at the start of the
  /// transition), so the toolbar can drop the space for the window controls.
  private func observeFullScreen(channel: FlutterMethodChannel) {
    guard let window else { return }
    let center = NotificationCenter.default
    for (name, value) in [
      (NSWindow.willEnterFullScreenNotification, true),
      (NSWindow.willExitFullScreenNotification, false),
    ] {
      observers.append(
        center.addObserver(forName: name, object: window, queue: .main) { _ in
          channel.invokeMethod("fullScreenChanged", arguments: value)
        })
    }
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "createTexture":
      let source = Int32((call.arguments as? Int) ?? 0)
      guard source == 0 || source == 1 else {
        result(FlutterError(code: "bad_source", message: "unknown source \(source)", details: nil))
        return
      }
      result(NSNumber(value: ensureTexture(source)))
    case "toggleFullScreen":
      window?.toggleFullScreen(nil)
      result(nil)
    case "startWindowDrag":
      if let w = window, let e = NSApp.currentEvent { w.performDrag(with: e) }
      result(nil)
    case "zoomWindow":
      window?.zoom(nil)
      result(nil)
    case "isFullScreen":
      result(window?.styleMask.contains(.fullScreen) ?? false)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func ensureTexture(_ source: Int32) -> Int64 {
    if let slot = slots[source] { return slot.id }
    let texture = RustVideoTexture(source: source)
    let id = registry.register(texture)
    let slot = TextureSlot(texture: texture, id: id, registry: registry)
    slots[source] = slot
    // The slot lives as long as the plugin; pass it unretained.
    let user = Unmanaged.passUnretained(slot).toOpaque()
    fpv_texture_set_frame_callback(source, { user in
      guard let user else { return }
      let s = Unmanaged<TextureSlot>.fromOpaque(user).takeUnretainedValue()
      // Called on a decode thread. The engine expects textureFrameAvailable
      // on the platform (main) thread (shell.cc DCHECK), so hop there,
      // coalescing hops that are already queued.
      if s.markPending() { DispatchQueue.main.async { s.notify() } }
    }, user)
    return id
  }

  /// Stop both sources and detach the callbacks before the engine shuts
  /// down, so no decode thread touches a destroyed engine on quit.
  static func shutdown() {
    fpv_texture_set_frame_callback(0, nil, nil)
    fpv_texture_set_frame_callback(1, nil, nil)
    fpv_receiver_stop()
    // Stopping closes the adapter on a helper thread; give it a moment so the chip is left idle.
    _ = fpv_sdr_session_stop_and_wait(2000)
  }

  deinit {
    observers.forEach(NotificationCenter.default.removeObserver)
    for (source, slot) in slots {
      fpv_texture_set_frame_callback(source, nil, nil)
      registry.unregisterTexture(slot.id)
    }
  }
}
