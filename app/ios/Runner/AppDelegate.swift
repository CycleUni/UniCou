import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  /// Lock-screen "question open" pilot; kept alive with the engine.
  private var questionLiveActivity: QuestionLiveActivity?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Class reminders (flutter_local_notifications) and pushes (firebase_messaging) both reach Flutter through
    // the app delegate, which forwards to every plugin; also shows them while the app is in the foreground.
    UNUserNotificationCenter.current().delegate = self as? UNUserNotificationCenterDelegate
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    // The projector pages keep the screen on while they are open (lib/shared/projector).
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "UniCouProjector") {
      let channel = FlutterMethodChannel(name: "com.cycleuni.unicou/projector", binaryMessenger: registrar.messenger())
      channel.setMethodCallHandler { call, result in
        if call.method == "keepAwake" {
          UIApplication.shared.isIdleTimerDisabled = (call.arguments as? Bool) ?? false
          result(nil)
        } else {
          result(FlutterMethodNotImplemented)
        }
      }
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "UniCouQuestionLive") {
      questionLiveActivity = QuestionLiveActivity(messenger: registrar.messenger())
    }
  }
}
