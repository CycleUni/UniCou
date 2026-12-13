import Foundation

#if canImport(ActivityKit)
  import ActivityKit

  /// Lock-screen "question open" pilot: what the Live Activity shows. ActivityKit matches the app and the widget
  /// extension by this type, so this one file belongs to both targets (Runner and QuestionLiveActivity).
  /// Ids and titles only: never answers. Nothing changes while it runs, so the content state is empty; the server
  /// only ends it (api/src/services/notify/liveActivities.ts).
  @available(iOS 16.1, *)
  struct QuestionActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {}

    var activityId: String
    var courseTitle: String
    var title: String
    /// When answering closes; nil = no timer.
    var endsAt: Date?
  }
#endif
