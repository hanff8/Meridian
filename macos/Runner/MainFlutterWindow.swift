import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.contentViewController = flutterViewController

    self.title = "Meridian"
    self.titleVisibility = .hidden
    self.titlebarAppearsTransparent = true
    self.styleMask.insert(.fullSizeContentView)
    self.minSize = NSSize(width: 900, height: 620)

    if let screenFrame = self.screen?.visibleFrame ?? NSScreen.main?.visibleFrame {
      let targetWidth = min(1180.0, screenFrame.width * 0.88)
      let targetHeight = min(760.0, screenFrame.height * 0.86)
      let originX = screenFrame.origin.x + (screenFrame.width - targetWidth) / 2.0
      let originY = screenFrame.origin.y + (screenFrame.height - targetHeight) / 2.0
      self.setFrame(
        NSRect(x: originX, y: originY, width: targetWidth, height: targetHeight),
        display: true
      )
    }

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
  }
}
