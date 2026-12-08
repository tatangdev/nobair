// SPDX-License-Identifier: GPL-2.0-or-later
import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.contentViewController = flutterViewController
    // Open large enough for two 16:9 tiles side by side, then remember the
    // user's size and position.
    self.setContentSize(NSSize(width: 1440, height: 900))
    self.center()
    self.setFrameAutosaveName("NobairMainWindow")
    self.backgroundColor = .black
    self.title = "Nobair"
    self.minSize = NSSize(width: 960, height: 600)
    // Unified toolbar: Flutter draws under the transparent title bar; the
    // traffic lights sit over the left of our toolbar (76 px reserved,
    // none in fullscreen where macOS hides them).
    self.titlebarAppearsTransparent = true
    self.titleVisibility = .hidden
    self.styleMask.insert(.fullSizeContentView)
    self.isMovableByWindowBackground = false

    RegisterGeneratedPlugins(registry: flutterViewController)
    VideoTexturePlugin.register(
      with: flutterViewController.registrar(forPlugin: "VideoTexturePlugin"), window: self)

    super.awakeFromNib()
  }
}
