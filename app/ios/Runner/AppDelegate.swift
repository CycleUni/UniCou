import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var examProtection: ExamProtection?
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
    // Exam papers: the app-switcher cover and screenshot / recording reports (SDD §22.68).
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "UniCouExamProtection") {
      examProtection = ExamProtection(messenger: registrar.messenger())
    }
  }
}

/// SDD §22.68: native protections while an exam paper can be answered (lib/features/exam/exam_native_protection.dart).
/// The launch screen covers the window while the scene is not active, so the app switcher shows no paper; screenshots
/// and recording or mirroring are reported to Dart as "screenshot" and "recording". Record only. Split View on an iPad
/// is noticed in Dart from the window size.
final class ExamProtection: NSObject, FlutterStreamHandler {
  private var active = false
  private var sink: FlutterEventSink?
  private var cover: UIView?
  private var observers: [NSObjectProtocol] = []

  init(messenger: FlutterBinaryMessenger) {
    super.init()
    FlutterMethodChannel(name: "com.cycleuni.unicou/exam_protection", binaryMessenger: messenger)
      .setMethodCallHandler { [weak self] call, result in
        guard let self, call.method == "setActive" else {
          result(FlutterMethodNotImplemented)
          return
        }
        result(self.setActive((call.arguments as? Bool) ?? false))
      }
    FlutterEventChannel(name: "com.cycleuni.unicou/exam_protection/events", binaryMessenger: messenger)
      .setStreamHandler(self)
  }

  /// Returns the state it starts in when turned on (already recorded or mirrored).
  private func setActive(_ on: Bool) -> Any? {
    guard on != active else { return nil }
    active = on
    let center = NotificationCenter.default
    guard on else {
      for o in observers { center.removeObserver(o) }
      observers = []
      hideCover()
      return nil
    }
    observers = [
      center.addObserver(forName: UIScene.willDeactivateNotification, object: nil, queue: .main) { [weak self] n in
        self?.showCover(n.object as? UIWindowScene)
      },
      center.addObserver(forName: UIScene.didActivateNotification, object: nil, queue: .main) { [weak self] _ in
        self?.hideCover()
      },
      center.addObserver(forName: UIApplication.userDidTakeScreenshotNotification, object: nil, queue: .main) { [weak self] _ in
        self?.emit("screenshot")
      },
      center.addObserver(forName: UIScreen.capturedDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
        if let self, self.isCaptured() { self.emit("recording") }
      },
    ]
    return ["recording": isCaptured()]
  }

  private func isCaptured() -> Bool {
    UIApplication.shared.connectedScenes.contains { scene in
      guard let s = scene as? UIWindowScene else { return false }
      if #available(iOS 17.0, *) { return s.traitCollection.sceneCaptureState == .active }
      return s.screen.isCaptured
    }
  }

  private func showCover(_ scene: UIWindowScene?) {
    guard active, cover == nil,
      let window = scene?.windows.first(where: { $0.isKeyWindow }) ?? scene?.windows.first
    else { return }
    let view = UIStoryboard(name: "LaunchScreen", bundle: nil).instantiateInitialViewController()?.view ?? UIView()
    if view.backgroundColor == nil { view.backgroundColor = .systemBackground }
    view.frame = window.bounds
    view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    window.addSubview(view)
    cover = view
  }

  private func hideCover() {
    cover?.removeFromSuperview()
    cover = nil
  }

  private func emit(_ kind: String) {
    if active { sink?(kind) }
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    sink = events
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    sink = nil
    return nil
  }
}
