import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/paper/paper.dart';
import '../../shared/widgets/empty_view.dart';
import '../../shared/widgets/error_view.dart';
import '../../shared/widgets/fill_scrollable.dart';
import '../stats/stats_models.dart' show formatRate;
import 'attendance_labels.dart';
import 'attendance_models.dart';
import 'attendance_repository.dart';

/// `courses.errHistoryDisabled` (T-CRS-08, D-19): the course hides students' own history.
bool isHistoryDisabled(Object e) => e is AppError && e.code == 'courses.errHistoryDisabled';

/// The clear "history is off" state shared by S-ATT-03 and S-GRD-01, or the generic error view.
Widget historyErrorView(BuildContext context, Object error, VoidCallback onRetry) => isHistoryDisabled(error)
    ? EmptyView(
        key: const ValueKey('history-disabled'),
        icon: Icons.visibility_off_outlined,
        message: AppLocalizations.of(context).myHistoryDisabled,
      )
    : ErrorView(error: error, onRetry: onRetry, describe: ErrorCodeMapper.describe);

/// S-ATT-03: the student's own record on every settled sheet, newest first, with totals.
class MyAttendancePage extends ConsumerWidget {
  const MyAttendancePage({super.key, required this.courseId});
  final String courseId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final value = ref.watch(myAttendanceProvider(courseId));
    void retry() => ref.invalidate(myAttendanceProvider(courseId));
    return Scaffold(
      appBar: AppBar(title: Text(l10n.myAttendance)),
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(myAttendanceProvider(courseId).future),
        child: value.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => FillScrollable(child: historyErrorView(context, e, retry)),
          data: (d) => d.rows.isEmpty
              ? FillScrollable(
                  child: EmptyView(
                    key: const ValueKey('my-attendance-empty'),
                    icon: Icons.event_available_outlined,
                    message: l10n.myAttendanceEmpty,
                  ),
                )
              : ListView(
                  key: const ValueKey('my-attendance'),
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  children: [
                    _Totals(data: d),
                    for (final r in d.rows) _Row(row: r),
                  ],
                ),
        ),
      ),
    );
  }
}

class _Totals extends StatelessWidget {
  const _Totals({required this.data});
  final MyAttendance data;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final d = data;
    Widget count(String label, int n, Color color) => Chip(
      avatar: CircleAvatar(backgroundColor: color, radius: 6),
      label: Text('$label $n'),
    );
    return Card(
      key: const ValueKey('my-attendance-totals'),
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n.myAttendanceRate(formatRate(d.attendanceRate)), style: theme.textTheme.headlineSmall),
            Text(l10n.attClosedSessions(d.closedSessions), style: theme.textTheme.bodySmall),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                count(l10n.attOnTime, d.onTime, statusColor(context, 'on_time')),
                count(l10n.attLate, d.late, statusColor(context, 'late')),
                count(l10n.attAbsent, d.absent, statusColor(context, 'absent')),
                count(l10n.attLeave, d.leave, statusColor(context, 'leave')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.row});
  final MyAttendanceRow row;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final r = row;
    final at = r.openedAt ?? r.closedAt;
    final status = r.status;
    return ListTile(
      key: ValueKey('my-att-${r.attendanceId}'),
      leading: Icon(r.mode == 'gps' ? Icons.location_on_outlined : (r.mode == 'manual' ? Icons.edit_note : Icons.bolt)),
      title: Text(r.title.isEmpty ? attModeLabel(l10n, r.mode) : r.title),
      subtitle: Text(
        [if (at != null) dateTime(at), if (r.checkedInAt != null) l10n.attCheckedInAt(clockTime(r.checkedInAt!)), ?r.leaveType].join(' · '),
      ),
      trailing: status == null
          ? Text(l10n.myNotOnRoster, style: TextStyle(color: scheme.outline))
          : PaperTag(attStatusLabel(l10n, status), variant: statusTagVariant(status)),
    );
  }
}
