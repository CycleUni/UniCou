import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  // One window only: without this the View menu offers "Show Tab Bar" and "Show All Tabs".
  override func applicationWillFinishLaunching(_ notification: Notification) {
    NSWindow.allowsAutomaticWindowTabbing = false
    super.applicationWillFinishLaunching(notification)
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
