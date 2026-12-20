import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../live_controller.dart' show liveProvider;
import '../live_state.dart';

/// Per-module views of a course's [LiveState]: a widget that only needs the Q&A wall (or the pulse, the monitor …)
/// watches one of these and rebuilds only when that slice changes, not on every unrelated event. Each module's
/// events are folded by its own reducer (`reduceQa`, `reducePulse` …); the socket still feeds one [liveProvider].
final liveAttendanceProvider = Provider.autoDispose.family<Map<String, LiveAttendance>, String>(
  (ref, courseId) => ref.watch(liveProvider(courseId).select((s) => s.attendance)),
);
final liveActivitiesProvider = Provider.autoDispose.family<Map<String, LiveActivity>, String>(
  (ref, courseId) => ref.watch(liveProvider(courseId).select((s) => s.activities)),
);
final liveQaProvider = Provider.autoDispose.family<LiveQa, String>(
  (ref, courseId) => ref.watch(liveProvider(courseId).select((s) => s.qa)),
);
final liveFeedbackProvider = Provider.autoDispose.family<LiveFeedback, String>(
  (ref, courseId) => ref.watch(liveProvider(courseId).select((s) => s.feedback)),
);
final livePulseProvider = Provider.autoDispose.family<LivePulse, String>(
  (ref, courseId) => ref.watch(liveProvider(courseId).select((s) => s.pulse)),
);
final liveMonitorProvider = Provider.autoDispose.family<Map<String, LiveMonitor>, String>(
  (ref, courseId) => ref.watch(liveProvider(courseId).select((s) => s.monitor)),
);
final liveExamWindowsProvider = Provider.autoDispose.family<Map<String, ExamWindowSignal>, String>(
  (ref, courseId) => ref.watch(liveProvider(courseId).select((s) => s.examWindows)),
);
final liveDrawProvider = Provider.autoDispose.family<LiveDraw?, String>(
  (ref, courseId) => ref.watch(liveProvider(courseId).select((s) => s.lastDraw)),
);
