import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  /// The App's layouts are drawn and tested from 320 pt wide.
  static let minimumSize = NSSize(width: 360, height: 560)
  static let defaultSize = NSSize(width: 1200, height: 800)

  static let paper = NSColor(name: nil) { appearance in
    appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
      ? NSColor(srgbRed: 0x18 / 255, green: 0x17 / 255, blue: 0x16 / 255, alpha: 1)
      : NSColor(srgbRed: 0xF7 / 255, green: 0xF5 / 255, blue: 0xF0 / 255, alpha: 1)
  }

  private var projector: ProjectorChannel?
  private var desktop: DesktopChannel?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    // Until the first frame: the paper of the appearance (tokens.dart), not Flutter's black.
    flutterViewController.backgroundColor = Self.paper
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
    desktop = DesktopChannel(window: self, messenger: flutterViewController.engine.binaryMessenger)

    super.awakeFromNib()
  }

  /// The menu bar's own commands (MainMenu.xib); the item's identifier is the command's name in desktop_shell.dart.
  @objc func runUniCouCommand(_ sender: NSMenuItem) {
    desktop?.run(sender.identifier?.rawValue ?? "")
  }

  /// The text field being edited is an NSTextView of Flutter's that becomes first responder.
  override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
    let done = super.makeFirstResponder(responder)
    desktop?.applyWritingHelp()
    return done
  }

  // Files dragged over the window; registered for only while a page takes them. The base class's versions are
  // NSDraggingDestination's, which NSWindow forwards to its delegate.
  @objc func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    let takes = !DesktopChannel.files(sender).isEmpty
    if takes { desktop?.dragging(true) }
    return takes ? .copy : []
  }

  @objc func draggingExited(_ sender: NSDraggingInfo?) { desktop?.dragging(false) }

  @objc func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    let files = DesktopChannel.files(sender)
    if !files.isEmpty { desktop?.drop(files) }
    return !files.isEmpty
  }
}

/// `com.cycleuni.unicou/desktop` (lib/core/platform/desktop_shell.dart): menu commands, dropped files, the clipboard's
/// picture, Finder, and the system's writing help.
class DesktopChannel: NSObject, NSTextViewDelegate {
  private weak var window: NSWindow?
  private let channel: FlutterMethodChannel
  private var writingHelp = true

  /// Flutter's text when Writing Tools began, or nil when the text view did not hold the same (then nothing is taken over).
  private var textBeforeWritingTools: String?

  init(window: NSWindow, messenger: FlutterBinaryMessenger) {
    self.window = window
    channel = FlutterMethodChannel(name: "com.cycleuni.unicou/desktop", binaryMessenger: messenger)
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "acceptDrops":
        if call.arguments as? Bool ?? false {
          self?.window?.registerForDraggedTypes([.fileURL])
        } else {
          self?.window?.unregisterDraggedTypes()
        }
        result(nil)
      case "reveal":
        if let path = call.arguments as? String {
          NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        }
        result(nil)
      case "clipboardImage":
        result(Self.clipboardImage().map { FlutterStandardTypedData(bytes: $0) })
      case "writingHelp":
        self?.writingHelp = call.arguments as? Bool ?? true
        self?.applyWritingHelp()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  /// Beeps when the page in front does not take the command, as macOS does for a key nothing handles.
  func run(_ command: String) {
    channel.invokeMethod("command", arguments: command) { if $0 as? Bool != true { NSSound.beep() } }
  }

  func dragging(_ over: Bool) { channel.invokeMethod("dragging", arguments: over) }

  func drop(_ files: [URL]) { channel.invokeMethod("drop", arguments: files.map(\.path)) }

  static func files(_ info: NSDraggingInfo) -> [URL] {
    info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
  }

  private static func clipboardImage() -> Data? {
    let board = NSPasteboard.general
    if let png = board.data(forType: .png) { return png }
    guard let tiff = board.data(forType: .tiff) else { return nil }
    return NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
  }

  /// Writing Tools and inline predictions in the field being edited: the system's default, or off during an exam.
  func applyWritingHelp() {
    guard let field = window?.firstResponder as? NSTextView else { return }
    if field.delegate == nil { field.delegate = self }
    if #available(macOS 14.0, *) { field.inlinePredictionType = writingHelp ? .default : .no }
    if #available(macOS 15.0, *) {
      field.writingToolsBehavior = writingHelp ? .default : .none
      field.allowedWritingToolsResultOptions = .plainText
    }
    field.isAutomaticTextCompletionEnabled = writingHelp
  }

  /// What Flutter itself has as the field's text; the text view's own string is only a mirror of it, and an old one
  /// while VoiceOver is on.
  private static func flutterText(_ field: NSTextView) -> String {
    let whole = NSRange(location: 0, length: Int(Int32.max))
    return field.attributedSubstring(forProposedRange: whole, actualRange: nil)?.string ?? ""
  }

  @available(macOS 15.0, *)
  func textViewWritingToolsWillBegin(_ textView: NSTextView) {
    let text = Self.flutterText(textView)
    textBeforeWritingTools = textView.string == text ? text : nil
  }

  /// Writing Tools edit the text view: hand their result to Flutter as typed text once they are done. Never when the text
  /// changed in Flutter meanwhile, nor an empty result: what the person wrote must not be lost.
  @available(macOS 15.0, *)
  func textViewWritingToolsDidEnd(_ textView: NSTextView) {
    let before = textBeforeWritingTools
    textBeforeWritingTools = nil
    let written = textView.string
    guard writingHelp, let before, !written.isEmpty, written != before, Self.flutterText(textView) == before else { return }
    textView.insertText(written, replacementRange: NSRange(location: 0, length: (before as NSString).length))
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
