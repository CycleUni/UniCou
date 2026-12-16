import Flutter
import Foundation

#if canImport(ActivityKit)
  import ActivityKit
#endif

/// Lock-screen "question open" pilot (LOCK_SCREEN_QUESTION, lib/core/lock_screen/lock_screen_platform.dart): starts,
/// updates and ends the question's Live Activity on the device, and hands its ActivityKit push token to Dart, which
/// tells the server so it can end it when the question closes while the app is not running. iOS 16.2+; older iOS
/// reports `supported: false` and the app shows nothing. ActivityKit is weak-linked (Runner's OTHER_LDFLAGS), so
/// iOS 15 still launches.
final class QuestionLiveActivity {
  private let channel: FlutterMethodChannel
  /// One token listener per shown question (by activity id).
  private var tokenTasks: [String: Task<Void, Never>] = [:]

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "com.cycleuni.unicou/question_live", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { return result(nil) }
      self.handle(call, result: result)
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
          Task { @MainActor in result(await self.show(args)) }
        case "end":
          let id = args["activity_id"] as? String
          Task { @MainActor in
            await self.end { $0.activityId == id }
            result(nil)
          }
        case "endAllExcept":
          let keep = Set(args["keep"] as? [String] ?? [])
          Task { @MainActor in
            await self.end { !keep.contains($0.activityId) }
            result(nil)
          }
        default:
          result(FlutterMethodNotImplemented)
        }
        return
      }
    #endif
    switch call.method {
    case "supported", "show": result(false)
    case "end", "endAllExcept": result(nil)
    default: result(FlutterMethodNotImplemented)
    }
  }

  #if canImport(ActivityKit)
    @available(iOS 16.2, *)
    @MainActor
    private func show(_ args: [String: Any]) async -> Bool {
      guard let id = args["activity_id"] as? String, let runNo = (args["run_no"] as? NSNumber)?.intValue else {
        return false
      }
      let endsAt = (args["ends_at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) }
      let content = ActivityContent(state: QuestionActivityAttributes.ContentState(endsAt: endsAt), staleDate: endsAt)
      let activity: Activity<QuestionActivityAttributes>
      if let shown = Activity<QuestionActivityAttributes>.activities.first(where: {
        $0.attributes.activityId == id && $0.attributes.runNo == runNo
          && $0.activityState != .ended && $0.activityState != .dismissed
      }) {
        // Shown already (or stale, past its old end): the timer changed, or the app restarted while it was up.
        await shown.update(content)
        activity = shown
      } else {
        // A listener left from an earlier activity of this question listens to one that is gone.
        tokenTasks.removeValue(forKey: id)?.cancel()
        let attributes = QuestionActivityAttributes(
          activityId: id,
          runNo: runNo,
          courseTitle: args["course_title"] as? String ?? "",
          title: args["title"] as? String ?? ""
        )
        do {
          activity = try Activity.request(attributes: attributes, content: content, pushType: .token)
        } catch {
          NSLog("question_live: request failed: \(error)")
          return false
        }
      }
      // Listen to its push token so the server always has the current one: once per activity, not on every update
      // (each new listener hands the token over again, and Dart sends it to the server again).
      if tokenTasks[id] == nil {
        tokenTasks[id] = Task { [weak self] in
          for await data in activity.pushTokenUpdates {
            let token = data.map { String(format: "%02x", $0) }.joined()
            await MainActor.run {
              self?.channel.invokeMethod("pushToken", arguments: ["activity_id": id, "token": token])
            }
          }
        }
      }
      return true
    }

    /// Ends ours that match, and waits for it, so a new run shown right after never finds the old one.
    @available(iOS 16.2, *)
    @MainActor
    private func end(where match: (QuestionActivityAttributes) -> Bool) async {
      for activity in Activity<QuestionActivityAttributes>.activities where match(activity.attributes) {
        tokenTasks.removeValue(forKey: activity.attributes.activityId)?.cancel()
        await activity.end(nil, dismissalPolicy: .immediate)
      }
    }
  #endif
}
