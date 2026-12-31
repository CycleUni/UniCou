import AuthenticationServices
import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var examProtection: ExamProtection?
  private var passkeySignIn: PasskeySignIn?
  private var foldRegions: FoldRegions?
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
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "UniCouPasskeys") {
      passkeySignIn = PasskeySignIn(messenger: registrar.messenger())
    }
    // Where the screen folds (SDD §22.84).
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "UniCouFold") {
      foldRegions = FoldRegions(registrar: registrar)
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

/// CycleUni passkeys (iOS 16+). `get` / `cancel`: the system's sheet when the sign-in page opens, and only if this
/// device has one (lib/shared/auth/passkey_offer.dart). `create` / `use`: adding one and confirming one's identity
/// (lib/shared/auth/passkeys_native.dart), where a failure is an error: "cancelled", "exists" or "unavailable". All need
/// the associated domain webcredentials:cycleuni.com, or iOS offers nothing.
final class PasskeySignIn: NSObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
  private var controller: ASAuthorizationController?
  private var reply: FlutterResult?
  /// A `create` or `use` the person asked for: its failures are answered as errors.
  private var deliberate = false

  init(messenger: FlutterBinaryMessenger) {
    super.init()
    FlutterMethodChannel(name: "com.cycleuni.unicou/passkeys", binaryMessenger: messenger)
      .setMethodCallHandler { [weak self] call, result in
        switch call.method {
        case "get": self?.get(call.arguments as? String, result)
        case "available":
          if #available(iOS 16.0, *) { result(true) } else { result(false) }
        case "create": self?.create(call.arguments as? String, result)
        case "use": self?.use(call.arguments as? String, result)
        case "cancel":
          self?.cancel()
          result(nil)
        default: result(FlutterMethodNotImplemented)
        }
      }
  }

  private static func object(_ json: String?) -> [String: Any]? {
    guard let data = json?.data(using: .utf8) else { return nil }
    return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
  }

  private static func descriptors(_ list: Any?) -> [Data] {
    (list as? [[String: Any]] ?? []).compactMap { ($0["id"] as? String).flatMap(decode) }
  }

  /// WebAuthn's creation options in, its registration answer out (both JSON).
  private func create(_ json: String?, _ result: @escaping FlutterResult) {
    cancel()
    guard #available(iOS 16.0, *), let options = Self.object(json),
      let rpId = (options["rp"] as? [String: Any])?["id"] as? String,
      let user = options["user"] as? [String: Any],
      let userID = (user["id"] as? String).flatMap(Self.decode),
      let name = user["name"] as? String,
      let challenge = (options["challenge"] as? String).flatMap(Self.decode)
    else {
      result(FlutterError(code: "unavailable", message: nil, details: nil))
      return
    }
    let request = ASAuthorizationPlatformPublicKeyCredentialProvider(relyingPartyIdentifier: rpId)
      .createCredentialRegistrationRequest(challenge: challenge, name: name, userID: userID)
    request.userVerificationPreference = .required
    if #available(iOS 17.4, *) {
      request.excludedCredentials = Self.descriptors(options["excludeCredentials"])
        .map { ASAuthorizationPlatformPublicKeyCredentialDescriptor(credentialID: $0) }
    }
    perform(request, result)
  }

  /// As `get`, but asked for: the sheet also offers another device's passkey.
  private func use(_ json: String?, _ result: @escaping FlutterResult) {
    cancel()
    guard #available(iOS 16.0, *), let options = Self.object(json),
      let rpId = options["rpId"] as? String,
      let challenge = (options["challenge"] as? String).flatMap(Self.decode)
    else {
      result(FlutterError(code: "unavailable", message: nil, details: nil))
      return
    }
    let request = ASAuthorizationPlatformPublicKeyCredentialProvider(relyingPartyIdentifier: rpId)
      .createCredentialAssertionRequest(challenge: challenge)
    request.userVerificationPreference = .required
    request.allowedCredentials = Self.descriptors(options["allowCredentials"])
      .map { ASAuthorizationPlatformPublicKeyCredentialDescriptor(credentialID: $0) }
    perform(request, result)
  }

  private func perform(_ request: ASAuthorizationRequest, _ result: @escaping FlutterResult) {
    let next = ASAuthorizationController(authorizationRequests: [request])
    next.delegate = self
    next.presentationContextProvider = self
    controller = next
    reply = result
    deliberate = true
    next.performRequests()
  }

  private func fail(_ code: String) {
    finish(deliberate ? FlutterError(code: code, message: nil, details: nil) : nil)
  }

  /// WebAuthn's request options in, its answer out (both JSON); nil when no passkey was chosen.
  private func get(_ json: String?, _ result: @escaping FlutterResult) {
    cancel()
    guard #available(iOS 16.0, *), let data = json?.data(using: .utf8),
      let options = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
      let rpId = options["rpId"] as? String,
      let challenge = (options["challenge"] as? String).flatMap(Self.decode)
    else {
      result(nil)
      return
    }
    let request = ASAuthorizationPlatformPublicKeyCredentialProvider(relyingPartyIdentifier: rpId)
      .createCredentialAssertionRequest(challenge: challenge)
    request.userVerificationPreference = .required
    let next = ASAuthorizationController(authorizationRequests: [request])
    next.delegate = self
    next.presentationContextProvider = self
    controller = next
    reply = result
    deliberate = false
    // No passkey here: it fails at once and shows nothing.
    next.performRequests(options: .preferImmediatelyAvailableCredentials)
  }

  private func cancel() {
    let old = controller
    fail("cancelled")
    if #available(iOS 16.0, *) { old?.cancel() }
  }

  private func finish(_ answer: Any?) {
    let reply = self.reply
    self.reply = nil
    controller = nil
    reply?(answer)
  }

  func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
    guard controller === self.controller else { return }
    if let c = authorization.credential as? ASAuthorizationPublicKeyCredentialRegistration {
      let id = Self.encode(c.credentialID)
      var response = ["clientDataJSON": Self.encode(c.rawClientDataJSON)]
      if let attestation = c.rawAttestationObject { response["attestationObject"] = Self.encode(attestation) }
      return answer(id, response)
    }
    guard let c = authorization.credential as? ASAuthorizationPublicKeyCredentialAssertion else { return fail("unavailable") }
    let id = Self.encode(c.credentialID)
    var response = [
      "clientDataJSON": Self.encode(c.rawClientDataJSON),
      "authenticatorData": Self.encode(c.rawAuthenticatorData),
      "signature": Self.encode(c.signature),
    ]
    if let user = c.userID as Data?, !user.isEmpty { response["userHandle"] = Self.encode(user) }
    answer(id, response)
  }

  private func answer(_ id: String, _ response: [String: String]) {
    let answer: [String: Any] = [
      "id": id, "rawId": id, "type": "public-key", "response": response, "clientExtensionResults": [String: Any](),
    ]
    let data = try? JSONSerialization.data(withJSONObject: answer)
    finish(data.flatMap { String(data: $0, encoding: .utf8) })
  }

  func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
    guard controller === self.controller else { return }
    let code = (error as? ASAuthorizationError)?.code
    if code != .canceled { NSLog("Passkeys not offered: %@", error.localizedDescription) }
    // 1006: matchedExcludedCredential (iOS 18), a passkey for this account is here already.
    fail(code == .canceled ? "cancelled" : code?.rawValue == 1006 ? "exists" : "unavailable")
  }

  func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
    let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
    return windows.first(where: \.isKeyWindow) ?? windows.first ?? ASPresentationAnchor()
  }

  private static func encode(_ data: Data) -> String {
    data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
      .replacingOccurrences(of: "=", with: "")
  }

  private static func decode(_ text: String) -> Data? {
    let base64 = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    return Data(base64Encoded: base64 + String(repeating: "=", count: (4 - base64.count % 4) % 4))
  }
}

/// SDD §22.84: tells Dart (lib/core/layout/ios_fold.dart) where the window folds, because Flutter's iOS engine reports no
/// display features: UIKit's reserved regions of the "division" kind (iOS 27.1), while they are active (held half open).
/// Sends `[window width, window height, left, top, right, bottom, …]` in points, four numbers for each region.
final class FoldRegions: NSObject, FlutterStreamHandler {
  private let registrar: FlutterPluginRegistrar
  private var probe: Probe?

  init(registrar: FlutterPluginRegistrar) {
    self.registrar = registrar
    super.init()
    FlutterEventChannel(name: "com.cycleuni.unicou/fold", binaryMessenger: registrar.messenger()).setStreamHandler(self)
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    guard Probe.division != nil, let view = registrar.viewController?.view else { return nil }
    probe?.removeFromSuperview()
    let next = Probe(frame: view.bounds)
    next.send = events
    // Hidden: it is laid out with the window but never drawn, touched or read out.
    next.isHidden = true
    next.isUserInteractionEnabled = false
    next.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    view.addSubview(next)
    probe = next
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    probe?.removeFromSuperview()
    probe = nil
    return nil
  }

  /// UIKit lays a view out again when the regions it read in `layoutSubviews` change.
  /// The API is looked up at run time, so the app also builds with an Xcode whose SDK does not have it yet.
  private final class Probe: UIView {
    static let division: NSObject? = {
      let make = NSSelectorFromString("divisionRegionKind")
      guard UIView.instancesRespond(to: read), let kind = NSClassFromString("UIViewReservedRegionKind") as? NSObject.Type,
        kind.responds(to: make)
      else { return nil }
      return kind.perform(make)?.takeUnretainedValue() as? NSObject
    }()
    private static let read = NSSelectorFromString("reservedRegionsOfKind:")

    var send: FlutterEventSink?
    private var last: [Double]?

    override func layoutSubviews() {
      super.layoutSubviews()
      let regions = perform(Self.read, with: Self.division)?.takeUnretainedValue() as? [NSObject] ?? []
      var now = [Double(bounds.width), Double(bounds.height)]
      for region in regions where region.value(forKey: "active") as? Bool ?? false {
        guard let f = (region.value(forKey: "frame") as? NSValue)?.cgRectValue else { continue }
        now += [Double(f.minX), Double(f.minY), Double(f.maxX), Double(f.maxY)]
      }
      if now != last { send?(now) }
      last = now
    }
  }
}
