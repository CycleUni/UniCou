import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/realtime/live_controller.dart';
import '../../core/realtime/live_socket.dart' show LiveStatus;
import 'attendance_models.dart';

/// This device just opened [sheet] (made it, or started a scheduled one): the console shows its live panel at once, from the
/// answer, and the channel confirms it.
void recordSheetOpened(WidgetRef ref, String courseId, AttendanceSheet sheet) {
  final live = ref.read(liveProvider(courseId).notifier);
  live.recordAttendanceOpened(
    id: sheet.id,
    mode: sheet.mode,
    title: sheet.title,
    openedAt: sheet.openedAt ?? 0,
    onTimeUntil: sheet.onTimeUntil ?? 0,
    closesAt: sheet.closesAt ?? 0,
    codeRequired: sheet.codeRequired,
  );
  // An open channel says it itself (`attendance.opened`).
  if (ref.read(liveProvider(courseId)).status != LiveStatus.open) unawaited(live.pollOnce());
}
