// SPDX-License-Identifier: GPL-2.0-or-later
import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)
    self.backgroundColor = .black
    self.title = "FPV Spectator"
    self.minSize = NSSize(width: 480, height: 320)

    RegisterGeneratedPlugins(registry: flutterViewController)
    VideoTexturePlugin.register(
      with: flutterViewController.registrar(forPlugin: "VideoTexturePlugin"), window: self)

    super.awakeFromNib()
  }
}
