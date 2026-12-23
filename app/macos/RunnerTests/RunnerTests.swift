import Cocoa
import FlutterMacOS
import Testing

@testable import UniCou

/// What only the runner can show: the menu bar's commands, dropped files, and the system's writing help
/// (docs/02-SDD.md §22.83). Run with `xcodebuild test -workspace Runner.xcworkspace -scheme Runner` after
/// `flutter build macos --debug`.
@MainActor
struct RunnerTests {
  @Test func menuItemsNameTheCommands() throws {
    let window = try #require(NSApp.windows.first { $0 is MainFlutterWindow })
    let action = #selector(MainFlutterWindow.runUniCouCommand(_:))
    #expect(window.responds(to: action))
    var keys: [String: String] = [:]
    func visit(_ menu: NSMenu) {
      for item in menu.items {
        if item.action == action { keys[item.identifier?.rawValue ?? "?"] = item.keyEquivalent }
        if let submenu = item.submenu { visit(submenu) }
      }
    }
    visit(try #require(NSApp.mainMenu))
    #expect(
      keys == [
        "home": "1", "courses": "2", "questions": "3", "timetable": "4", "notifications": "5", "settings": ",",
        "back": "[", "refresh": "r",
      ])
  }

  @Test func commandsAndDropsReachTheApp() throws {
    let messenger = Messenger()
    let desktop = DesktopChannel(window: NSWindow(), messenger: messenger)
    desktop.run("courses")
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("題目 1.csv")
    try Data("a".utf8).write(to: file)
    desktop.drop([file])
    #expect(messenger.sent.map(\.method) == ["command", "drop"])
    #expect(messenger.sent[0].arguments as? String == "courses")
    #expect(messenger.sent[1].arguments as? [String] == [file.path])
  }

  @Test func onlyFilesAreTaken() throws {
    let window = try #require(NSApp.windows.first { $0 is MainFlutterWindow } as? MainFlutterWindow)
    let board = NSPasteboard(name: .init("unicou-test"))
    defer { board.releaseGlobally() }
    board.clearContents()
    board.setString("text", forType: .string)
    #expect(window.draggingEntered(Drag(board)) == [])
    #expect(!window.performDragOperation(Drag(board)))
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("a.csv")
    try Data("a".utf8).write(to: file)
    board.clearContents()
    board.writeObjects([file as NSURL])
    #expect(DesktopChannel.files(Drag(board)).map(\.lastPathComponent) == ["a.csv"])
    #expect(window.draggingEntered(Drag(board)) == .copy)
    window.draggingExited(nil)
  }

  @available(macOS 15.0, *)
  @Test func writingHelpIsOffDuringAnExam() {
    let messenger = Messenger()
    let (window, field) = Self.editing()
    let desktop = DesktopChannel(window: window, messenger: messenger)
    messenger.call("writingHelp", false)
    #expect(field.writingToolsBehavior == .none)
    #expect(field.inlinePredictionType == .no)
    #expect(!field.isAutomaticTextCompletionEnabled)
    messenger.call("writingHelp", true)
    #expect(field.writingToolsBehavior == .default)
    #expect(field.inlinePredictionType == .default)
    #expect(field.isAutomaticTextCompletionEnabled)
    withExtendedLifetime(desktop) {}
  }

  @available(macOS 15.0, *)
  @Test func aRewriteReachesFlutterAndNeverLosesText() {
    let messenger = Messenger()
    let (window, field) = Self.editing()
    let desktop = DesktopChannel(window: window, messenger: messenger)
    /// Writing Tools run on `field`; `during` is what happens meanwhile.
    func rewrite(_ text: String, mirror: String, to result: String, during: () -> Void = {}) -> String {
      field.flutterText = text
      field.string = mirror
      desktop.textViewWritingToolsWillBegin(field)
      field.string = result
      during()
      desktop.textViewWritingToolsDidEnd(field)
      return field.flutterText
    }
    #expect(rewrite("helo 👋", mirror: "helo 👋", to: "Hello 👋") == "Hello 👋")
    #expect(rewrite("mine", mirror: "mine", to: "mine") == "mine")
    #expect(rewrite("mine", mirror: "mine", to: "") == "mine")
    #expect(rewrite("mine", mirror: "old", to: "Old.") == "mine")
    #expect(rewrite("mine", mirror: "mine", to: "Mine.") { field.flutterText = "mine, more" } == "mine, more")
    messenger.call("writingHelp", false)
    #expect(rewrite("mine", mirror: "mine", to: "Mine.") == "mine")
  }

  private static func editing() -> (NSWindow, Field) {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 200), styleMask: .titled, backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    let field = Field(frame: NSRect(x: 0, y: 0, width: 200, height: 200))
    window.contentView?.addSubview(field)
    window.makeFirstResponder(field)
    return (window, field)
  }
}

/// As Flutter's text input: its own text, with the text view's string only a copy.
private class Field: NSTextView {
  var flutterText = ""

  override func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? {
    let text = flutterText as NSString
    guard range.location < text.length else { return nil }
    return NSAttributedString(string: text.substring(with: NSRange(location: range.location, length: min(range.length, text.length - range.location))))
  }

  override func insertText(_ string: Any, replacementRange: NSRange) {
    flutterText = (flutterText as NSString).replacingCharacters(in: replacementRange, with: string as? String ?? "")
  }
}

private class Messenger: NSObject, FlutterBinaryMessenger {
  var sent: [FlutterMethodCall] = []
  private var handler: FlutterBinaryMessageHandler?

  func send(onChannel channel: String, message: Data?) { send(onChannel: channel, message: message, binaryReply: nil) }

  func send(onChannel channel: String, message: Data?, binaryReply callback: FlutterBinaryReply?) {
    if let message { sent.append(FlutterStandardMethodCodec.sharedInstance().decodeMethodCall(message)) }
  }

  func setMessageHandlerOnChannel(_ channel: String, binaryMessageHandler handler: FlutterBinaryMessageHandler?) -> FlutterBinaryMessengerConnection {
    self.handler = handler
    return 0
  }

  func cleanUpConnection(_ connection: FlutterBinaryMessengerConnection) {}

  func call(_ method: String, _ arguments: Any?) {
    handler?(FlutterStandardMethodCodec.sharedInstance().encode(FlutterMethodCall(methodName: method, arguments: arguments))) { _ in }
  }
}

private class Drag: NSObject, NSDraggingInfo {
  init(_ board: NSPasteboard) { draggingPasteboard = board }

  let draggingPasteboard: NSPasteboard
  var draggingDestinationWindow: NSWindow?
  var draggingSourceOperationMask: NSDragOperation = .copy
  var draggingLocation = NSPoint.zero
  var draggedImageLocation = NSPoint.zero
  var draggedImage: NSImage?
  var draggingSource: Any?
  var draggingSequenceNumber = 1
  var draggingFormation = NSDraggingFormation.default
  var animatesToDestination = false
  var numberOfValidItemsForDrop = 1
  var springLoadingHighlight = NSSpringLoadingHighlight.none

  func slideDraggedImage(to screenPoint: NSPoint) {}
  func resetSpringLoading() {}
  func enumerateDraggingItems(
    options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass],
    searchOptions: [NSPasteboard.ReadingOptionKey: Any],
    using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
  ) {}
}
