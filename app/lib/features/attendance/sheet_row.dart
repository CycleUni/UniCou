import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../ai_changes/ai_mark.dart';
import '../courses/courses_repository.dart' show courseZoneProvider;
import 'attendance_labels.dart';
import 'attendance_models.dart';

/// One attendance sheet in a list: the course's history, or the scheduled sheets still to come.
class AttendanceSheetRow extends ConsumerWidget {
  const AttendanceSheetRow({
    super.key,
    required this.courseId,
    required this.sheet,
    required this.onTap,
    this.selected = false,
    this.first = false,
  });
  final String courseId;
  final AttendanceSheet sheet;
  final VoidCallback onTap;
  final bool selected;

  /// See [UListRow.first].
  final bool first;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final zone = ref.watch(courseZoneProvider(courseId));
    final l10n = AppLocalizations.of(context);
    final s = sheet;
    // A sheet without a name of its own is called by this time.
    final at = zone.text(l10n, s.openedAt ?? s.createdAt);
    return UListRow(
      key: ValueKey('sheet-${s.id}'),
      selected: selected,
      first: first,
      leading: Icon(s.mode == 'gps' ? AppIcons.mapPin : (s.mode == 'manual' ? AppIcons.notebookPen : AppIcons.userCheck)),
      title: AiMarked(
        courseId: courseId,
        target: 'attendance',
        id: s.id,
        child: Text(s.title.isEmpty ? attModeLabel(l10n, s.mode) : s.title),
      ),
      subtitle: Text(
        [
          if (s.status == 'scheduled' && s.scheduledOpenAt != null)
            l10n.attScheduledFor(zone.text(l10n, s.scheduledOpenAt!))
          else if (at != s.title)
            at,
          attModeLabel(l10n, s.mode),
          attPhaseLabel(l10n, s.status),
          if (s.counts case final counts?)
            for (final (status, n) in counts.all) '${attStatusLabel(l10n, status)} $n',
        ].join(' · '),
      ),
      // A sheet that has not opened has no records to count; a closed one says how many of each kind.
      trailing: s.counts != null || s.recordCount == null || s.status == 'scheduled' ? null : Text(l10n.attRecordCount(s.recordCount!)),
      onTap: onTap,
    );
  }
}
