import Foundation

#if canImport(ActivityKit)
  import ActivityKit

  /// Lock-screen "question open" pilot: what the Live Activity shows. ActivityKit matches the app and the widget
  /// extension by this type, so this one file belongs to both targets (Runner and QuestionLiveActivity).
  /// Ids and titles only: never answers.
  @available(iOS 16.1, *)
  struct QuestionActivityAttributes: ActivityAttributes {
    /// Changes while it runs: the teacher may extend or stop the timer. The server's end push sends `{}` (no timer).
    struct ContentState: Codable, Hashable {
      /// When answering closes; nil = no timer.
      var endsAt: Date?
    }

    var activityId: String
    /// A new run of the same question is a new Live Activity.
    var runNo: Int
    var courseTitle: String
    var title: String
  }
#endif
