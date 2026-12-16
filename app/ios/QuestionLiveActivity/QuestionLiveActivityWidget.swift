import ActivityKit
import SwiftUI
import WidgetKit

/// Lock-screen "question open" pilot: the Live Activity's look on the lock screen and in the Dynamic Island.
/// Lives in the QuestionLiveActivity widget extension (see README.md here); the data comes from
/// Runner/QuestionActivityAttributes.swift, which belongs to both targets. Ids and titles only, never answers.
@main
struct QuestionLiveActivityBundle: WidgetBundle {
  var body: some Widget {
    QuestionLiveActivityWidget()
  }
}

struct QuestionLiveActivityWidget: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: QuestionActivityAttributes.self) { context in
      QuestionLockScreenView(attributes: context.attributes, endsAt: context.state.endsAt)
        .padding(16)
    } dynamicIsland: { context in
      DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
          Image(systemName: "questionmark.bubble.fill")
            .font(.title2)
        }
        DynamicIslandExpandedRegion(.trailing) {
          QuestionCountdown(endsAt: context.state.endsAt)
            .font(.title3.monospacedDigit())
        }
        DynamicIslandExpandedRegion(.bottom) {
          VStack(alignment: .leading, spacing: 2) {
            Text(context.attributes.headline).font(.headline).lineLimit(2)
            if !context.attributes.title.isEmpty {
              Text(context.attributes.courseTitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
      } compactLeading: {
        Image(systemName: "questionmark.bubble.fill")
      } compactTrailing: {
        QuestionCountdown(endsAt: context.state.endsAt)
          .monospacedDigit()
          .frame(maxWidth: 48)
      } minimal: {
        Image(systemName: "questionmark.bubble.fill")
      }
    }
  }
}

struct QuestionLockScreenView: View {
  let attributes: QuestionActivityAttributes
  let endsAt: Date?

  var body: some View {
    HStack(alignment: .center, spacing: 12) {
      Image(systemName: "questionmark.bubble.fill")
        .font(.title2)
        .foregroundStyle(.tint)
      VStack(alignment: .leading, spacing: 2) {
        Text(attributes.headline).font(.headline).lineLimit(2)
        if !attributes.title.isEmpty {
          Text(attributes.courseTitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
        }
      }
      Spacer(minLength: 8)
      QuestionCountdown(endsAt: endsAt)
        .font(.title2.monospacedDigit())
    }
  }
}

/// Counts down to when answering closes; nothing when the question has no timer (or the time has passed).
struct QuestionCountdown: View {
  let endsAt: Date?

  var body: some View {
    if let endsAt, endsAt > Date() {
      Text(timerInterval: Date()...endsAt, countsDown: true)
        .multilineTextAlignment(.trailing)
    }
  }
}

extension QuestionActivityAttributes {
  /// The question's title, or the course's when the question has none (a quick question).
  var headline: String { title.isEmpty ? courseTitle : title }
}
