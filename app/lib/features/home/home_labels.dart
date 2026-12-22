import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../attendance/attendance_labels.dart' show weekdayLabel;
import '../courses/course_models.dart';
import 'home_models.dart';

String _two(int n) => n.toString().padLeft(2, '0');

/// Kind line of a live row (attendance, or the activity kind).
String homeLiveKindLabel(AppLocalizations l, HomeLive item) {
  if (item.isAttendance) return l.homeKindAttendance;
  return switch (item.activityKind) {
    'quick' => l.homeKindQuick,
    'set' => l.homeKindSet,
    'exam' => l.homeKindExam,
    'peer' => l.homeKindPeer,
    _ => l.homeKindQuestion,
  };
}

IconData homeLiveIcon(HomeLive item) {
  if (item.isAttendance) return AppIcons.userCheck;
  return switch (item.activityKind) {
    'quick' => AppIcons.zap,
    'set' => AppIcons.library,
    'exam' => AppIcons.clipboardList,
    'peer' => AppIcons.messageSquareText,
    _ => AppIcons.fileQuestionMark,
  };
}

/// Due time relative to [now] (device local time): today / tomorrow / Friday 23:59, or a date further out.
String relativeDue(AppLocalizations l, int dueAt, DateTime now) {
  final due = DateTime.fromMillisecondsSinceEpoch(dueAt);
  if (!due.isAfter(now)) return l.homeDuePassed;
  final time = '${_two(due.hour)}:${_two(due.minute)}';
  final days = DateTime(due.year, due.month, due.day).difference(DateTime(now.year, now.month, now.day)).inDays;
  if (days == 0) return l.homeDueToday(time);
  if (days == 1) return l.homeDueTomorrow(time);
  if (days < 7) return l.homeDueWeekday(l.weekdayFull(weekdayLabel(l, due.weekday % 7)), time);
  final date = due.year == now.year ? '${due.month}/${due.day}' : '${due.year}/${due.month}/${due.day}';
  return l.homeDueDate(date, time);
}

/// Morning / afternoon / evening greeting by the hour of [taipei] (a Taipei wall-clock time).
String homeGreeting(AppLocalizations l, DateTime taipei) {
  final h = taipei.hour;
  if (h >= 5 && h < 12) return l.homeGreetingMorning;
  if (h >= 12 && h < 18) return l.homeGreetingAfternoon;
  return l.homeGreetingEvening;
}

/// The greeting with a name (just the greeting without a name).
String homeGreetingLine(AppLocalizations l, DateTime taipei, String name) {
  final g = homeGreeting(l, taipei);
  return name.trim().isEmpty ? g : l.homeGreetingNamed(g, name.trim());
}

/// Month, day and weekday for a Taipei wall-clock time.
String homeDateLine(AppLocalizations l, DateTime taipei) =>
    l.homeDate(taipei.month, taipei.day, l.weekdayFull(weekdayLabel(l, taipei.weekday % 7)));

/// Today's classes, to-dos and unread announcements in one line (parts that are zero are left out). Empty when there is nothing to
/// count: "no classes today" is said once, by the today section or the all-clear card below.
String homeSummaryLine(AppLocalizations l, HomeSummary s) => [
  if (s.live.any((x) => x.role.isStaff || !x.done)) l.homeSummaryLive(s.live.where((x) => x.role.isStaff || !x.done).length),
  if (s.today.isNotEmpty) l.homeSummaryClasses(s.today.length),
  if (s.todo.isNotEmpty) l.homeSummaryTodo(s.todo.length),
  if (s.unreadCount > 0) l.homeSummaryUnread(s.unreadCount),
].join(' · ');

/// Filled action of a live card: open console (staff), check in (attendance), view (peer review), else answer.
String homeLiveActionLabel(AppLocalizations l, HomeLive item) {
  if (item.role.isStaff) return l.homeActionConsole;
  if (item.isAttendance) return l.homeActionCheckIn;
  if (item.activityKind == 'peer') return l.homeActionView;
  return l.homeActionAnswer;
}

/// How urgent a due time is: drives the colour of the due chip.
enum DueUrgency {
  /// Past or within 24 h.
  urgent,

  /// Within 3 days.
  soon,

  /// Later, or no due time.
  later,
}

DueUrgency dueUrgency(int? dueAt, DateTime now) {
  if (dueAt == null) return DueUrgency.later;
  final left = dueAt - now.millisecondsSinceEpoch;
  if (left <= const Duration(hours: 24).inMilliseconds) return DueUrgency.urgent;
  if (left <= const Duration(days: 3).inMilliseconds) return DueUrgency.soon;
  return DueUrgency.later;
}

/// How long ago [ms] was, from [now] (device local time): just now / minutes / hours / yesterday / days / 11/2.
String relativePast(AppLocalizations l, int ms, DateTime now) {
  final t = DateTime.fromMillisecondsSinceEpoch(ms);
  final ago = now.difference(t);
  if (ago.inMinutes < 1) return l.homeRelJustNow;
  if (ago.inMinutes < 60) return l.homeRelMinutes(ago.inMinutes);
  final days = DateTime(now.year, now.month, now.day).difference(DateTime(t.year, t.month, t.day)).inDays;
  if (days <= 0) return l.homeRelHours(ago.inHours);
  if (days == 1) return l.homeRelYesterday;
  if (days < 7) return l.homeRelDays(days);
  return t.year == now.year ? '${t.month}/${t.day}' : '${t.year}/${t.month}/${t.day}';
}
