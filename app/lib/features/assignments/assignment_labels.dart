import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import '../attendance/attendance_labels.dart' show dateTime;
import 'assignment_models.dart';

export '../attendance/attendance_labels.dart' show dateTime;

String hwStatusLabel(AppLocalizations l, String status) => switch (status) {
  'draft' => l.hwStatusDraft,
  'published' => l.hwStatusPublished,
  _ => l.hwStatusClosed,
};

String hwDueLabel(AppLocalizations l, int? dueAt) => dueAt == null ? l.hwNoDue : l.hwDueAt(dateTime(dueAt));

/// Student view of an assignment: submitted, open and not yet submitted, or missed.
String hwStudentState(AppLocalizations l, Assignment a, DateTime now) {
  if (a.mySubmission != null) return l.hwSubmitted;
  return a.acceptsSubmissions(now) ? l.hwNotSubmitted : l.hwMissed;
}

class HwStatusChip extends StatelessWidget {
  const HwStatusChip({super.key, required this.status});
  final String status;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (bg, fg) = switch (status) {
      'published' => (scheme.primaryContainer, scheme.onPrimaryContainer),
      'draft' => (scheme.surfaceContainerHighest, scheme.onSurfaceVariant),
      _ => (scheme.errorContainer, scheme.onErrorContainer),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12)),
      child: Text(hwStatusLabel(AppLocalizations.of(context), status), style: TextStyle(color: fg, fontSize: 12)),
    );
  }
}
