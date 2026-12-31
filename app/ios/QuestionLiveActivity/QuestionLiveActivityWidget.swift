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
  /// The expanded island's round corners cut off text at its edges.
  private static let cornerInset: CGFloat = 8

  var body: some WidgetConfiguration {
    ActivityConfiguration(for: QuestionActivityAttributes.self) { context in
      QuestionLockScreenView(attributes: context.attributes, endsAt: context.state.endsAt)
        .padding(16)
    } dynamicIsland: { context in
      DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
          Image(systemName: "questionmark.bubble.fill")
            .font(.title2)
            .padding(.leading, Self.cornerInset)
        }
        DynamicIslandExpandedRegion(.trailing) {
          QuestionCountdown(endsAt: context.state.endsAt)
            .font(.title3.monospacedDigit())
            .padding(.trailing, Self.cornerInset)
        }
        DynamicIslandExpandedRegion(.bottom) {
          VStack(alignment: .leading, spacing: 2) {
            Text(context.attributes.headline).font(.headline).lineLimit(2)
            if !context.attributes.title.isEmpty {
              Text(context.attributes.courseTitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, Self.cornerInset)
          .padding(.bottom, 4)
        }
      } compactLeading: {
        Image(systemName: "questionmark.bubble.fill")
      } compactTrailing: {
        QuestionCountdown(endsAt: context.state.endsAt)
          .monospacedDigit()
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

  private static func widest(_ left: TimeInterval) -> String {
    if left >= 36_000 { return "00:00:00" }
    return left >= 3_600 ? "0:00:00" : "00:00"
  }

  var body: some View {
    let now = Date()
    if let endsAt, endsAt > now {
      // A timer text takes all the width it is offered (half the lock screen's row, a wide island), so a hidden text as
      // wide as the countdown can get sets the width.
      Text(verbatim: Self.widest(endsAt.timeIntervalSince(now)))
        .hidden()
        .overlay(alignment: .trailing) {
          Text(timerInterval: now...endsAt, countsDown: true)
            .multilineTextAlignment(.trailing)
        }
    }
  }
}

extension QuestionActivityAttributes {
  /// The question's title, or the course's when the question has none (a quick question).
  var headline: String { title.isEmpty ? courseTitle : title }
}
