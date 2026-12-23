import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  /// The App's layouts are drawn and tested from 320 pt wide.
  static let minimumSize = NSSize(width: 360, height: 560)
  static let defaultSize = NSSize(width: 1200, height: 800)

  private var projector: ProjectorChannel?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.contentViewController = flutterViewController
    contentMinSize = Self.minimumSize
    // The first start: centered, never larger than the screen. Later ones: where the window was left.
    if !setFrameUsingName("MainWindow") {
      let room = (screen ?? NSScreen.main)?.visibleFrame.size ?? Self.defaultSize
      setContentSize(NSSize(width: min(Self.defaultSize.width, room.width), height: min(Self.defaultSize.height, room.height - 40)))
      center()
    }
    setFrameAutosaveName("MainWindow")

    RegisterGeneratedPlugins(registry: flutterViewController)
    projector = ProjectorChannel(window: self, messenger: flutterViewController.engine.binaryMessenger)

    super.awakeFromNib()
  }
}

/// `com.cycleuni.unicou/projector` (lib/shared/projector): keeps the display on and the window full screen while a
/// projector page is shown.
class ProjectorChannel {
  private weak var window: NSWindow?
  private var activity: NSObjectProtocol?
  private let channel: FlutterMethodChannel

  init(window: NSWindow, messenger: FlutterBinaryMessenger) {
    self.window = window
    channel = FlutterMethodChannel(name: "com.cycleuni.unicou/projector", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "keepAwake":
        self?.keepAwake(call.arguments as? Bool ?? false)
        result(nil)
      case "isFullscreen":
        result(self?.isFullscreen ?? false)
      case "setFullscreen":
        self?.setFullscreen(call.arguments as? Bool ?? false)
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private var isFullscreen: Bool { window?.styleMask.contains(.fullScreen) ?? false }

  private func setFullscreen(_ on: Bool) {
    if on != isFullscreen { window?.toggleFullScreen(nil) }
  }

  private func keepAwake(_ on: Bool) {
    if on, activity == nil {
      activity = ProcessInfo.processInfo.beginActivity(
        options: [.idleDisplaySleepDisabled, .userInitiated], reason: "Projecting to a class")
    } else if !on, let running = activity {
      ProcessInfo.processInfo.endActivity(running)
      activity = nil
    }
  }
}
