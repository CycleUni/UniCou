import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import '../attendance/attendance_labels.dart' show weekdayLabel;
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
  if (item.isAttendance) return Icons.how_to_reg_outlined;
  return switch (item.activityKind) {
    'quick' => Icons.bolt_outlined,
    'set' => Icons.library_books_outlined,
    'exam' => Icons.assignment_outlined,
    'peer' => Icons.reviews_outlined,
    _ => Icons.quiz_outlined,
  };
}

/// Due time relative to [now] (device local time): 今天 / 明天 / 週五 23:59, or a date further out.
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

/// `M/D HH:MM` (device local time) for announcement rows.
String shortDateTime(int ms) {
  final t = DateTime.fromMillisecondsSinceEpoch(ms);
  return '${t.month}/${t.day} ${_two(t.hour)}:${_two(t.minute)}';
}
