import Flutter
import Foundation

#if canImport(ActivityKit)
  import ActivityKit
#endif

/// Lock-screen "question open" pilot (LOCK_SCREEN_QUESTION, lib/core/lock_screen/lock_screen_platform.dart): starts
/// and ends the question's Live Activity on the device, and hands its ActivityKit push token to Dart, which tells the
/// server so it can end it when the question closes while the app is not running. iOS 16.2+; older iOS reports
/// `supported: false` and the app shows nothing.
final class QuestionLiveActivity {
  private let channel: FlutterMethodChannel
  /// One token listener per shown question (by activity id).
  private var tokenTasks: [String: Task<Void, Never>] = [:]

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "com.cycleuni.unicou/question_live", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result) ?? result(nil)
    }
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    #if canImport(ActivityKit)
      if #available(iOS 16.2, *) {
        switch call.method {
        case "supported":
          result(ActivityAuthorizationInfo().areActivitiesEnabled)
        case "show":
          result(show(args))
        case "end":
          if let id = args["activity_id"] as? String { end(id) }
          result(nil)
        default:
          result(FlutterMethodNotImplemented)
        }
        return
      }
    #endif
    switch call.method {
    case "supported", "show": result(false)
    case "end": result(nil)
    default: result(FlutterMethodNotImplemented)
    }
  }

  #if canImport(ActivityKit)
    @available(iOS 16.2, *)
    private func show(_ args: [String: Any]) -> Bool {
      guard let id = args["activity_id"] as? String else { return false }
      let endsAt = (args["ends_at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) }
      // Shown already (the app restarted while it was up): listen to its token again so the server gets it.
      let activity: Activity<QuestionActivityAttributes>
      if let shown = Activity<QuestionActivityAttributes>.activities.first(where: { $0.attributes.activityId == id }) {
        activity = shown
      } else {
        let attributes = QuestionActivityAttributes(
          activityId: id,
          courseTitle: args["course_title"] as? String ?? "",
          title: args["title"] as? String ?? "",
          endsAt: endsAt
        )
        do {
          activity = try Activity.request(
            attributes: attributes,
            content: ActivityContent(state: .init(), staleDate: endsAt),
            pushType: .token
          )
        } catch {
          NSLog("question_live: request failed: \(error)")
          return false
        }
      }
      tokenTasks[id]?.cancel()
      tokenTasks[id] = Task { [weak self] in
        for await data in activity.pushTokenUpdates {
          let token = data.map { String(format: "%02x", $0) }.joined()
          await MainActor.run {
            self?.channel.invokeMethod("pushToken", arguments: ["activity_id": id, "token": token])
          }
        }
      }
      return true
    }

    @available(iOS 16.2, *)
    private func end(_ id: String) {
      tokenTasks.removeValue(forKey: id)?.cancel()
      for activity in Activity<QuestionActivityAttributes>.activities where activity.attributes.activityId == id {
        Task { await activity.end(nil, dismissalPolicy: .immediate) }
      }
    }
  #endif
}
