import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/realtime/course_changed.dart';
import '../../core/theme/app_icons.dart';
import '../../core/time/course_zone.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/paper/paper.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/empty_view.dart';
import '../../shared/widgets/error_view.dart';
import '../../shared/widgets/fill_scrollable.dart';
import '../courses/courses_repository.dart' show courseZoneProvider;
import '../stats/stats_models.dart' show formatRate;
import 'attendance_labels.dart';
import 'attendance_models.dart';
import 'attendance_repository.dart';

/// `courses.errHistoryDisabled` (T-CRS-08, D-19): the course hides students' own history.
bool isHistoryDisabled(Object e) => e is AppError && e.code == 'courses.errHistoryDisabled';

/// The clear "history is off" state shared by S-ATT-03 and S-GRD-01, or the generic error view.
Widget historyErrorView(BuildContext context, Object error, VoidCallback onRetry) => isHistoryDisabled(error)
    // D22: the teacher turned this record off — no-permission, with who to ask; never a retry or create.
    ? EmptyView(
        key: const ValueKey('history-disabled'),
        icon: AppIcons.eyeOff,
        kind: EmptyKind.noPermission,
        message: AppLocalizations.of(context).myHistoryDisabled,
        hint: AppLocalizations.of(context).emptyNoPermissionHint,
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
    // A teacher changed one of my records (the server sends it to me only): read my history once.
    listenCourseChanged(ref, courseId, 'attendance', () => ref.invalidate(myAttendanceProvider(courseId)));
    void retry() => ref.invalidate(myAttendanceProvider(courseId));
    return UPage(
      title: Text(l10n.myAttendance),
      body: URefresh(
        onRefresh: () => ref.refresh(myAttendanceProvider(courseId).future),
        child: value.when(
          loading: () => const Center(child: USpinner()),
          error: (e, _) => FillScrollable(child: historyErrorView(context, e, retry)),
          data: (d) => d.rows.isEmpty
              ? FillScrollable(
                  child: EmptyView(
                    key: const ValueKey('my-attendance-empty'),
                    icon: AppIcons.calendarCheck,
                    kind: EmptyKind.ended,
                    message: l10n.myAttendanceEmpty,
                  ),
                )
              : PageInsets(
                  width: PageWidth.list,
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 16).clearOfBottom(context),
                  builder: (context, padding) => ListView(
                    key: const ValueKey('my-attendance'),
                    padding: padding,
                    children: [
                      _Totals(data: d),
                      for (var i = 0; i < d.rows.length; i++)
                        _Row(row: d.rows[i], zone: ref.watch(courseZoneProvider(courseId)), first: i == 0),
                    ],
                  ),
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
    Widget count(String label, int n, Color color) => StatusCountTag(label: label, value: n, color: color);
    // The head of the record: the rate and the counts on the page itself, above the object rows.
    return Padding(
      key: const ValueKey('my-attendance-totals'),
      padding: const EdgeInsets.fromLTRB(0, 4, 0, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.myAttendanceRate(formatRate(d.attendanceRate)), style: theme.textTheme.headlineSmall?.numerals),
          // Out of what the rate is out of: the rows below also have the sheets the student was not on the roster of.
          Text(l10n.myStatsAttendedOf(d.onTime + d.late + d.absent + d.leave, d.onTime + d.late), style: theme.textTheme.bodySmall),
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
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.row, required this.zone, this.first = false});
  final CourseZone zone;
  final MyAttendanceRow row;
  final bool first;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final r = row;
    final at = r.openedAt ?? r.closedAt;
    final status = r.status;
    return UListRow(
      key: ValueKey('my-att-${r.attendanceId}'),
      first: first,
      leading: Icon(r.mode == 'gps' ? AppIcons.mapPin : (r.mode == 'manual' ? AppIcons.notebookPen : AppIcons.userCheck)),
      title: Text(r.title.isEmpty ? attModeLabel(l10n, r.mode) : r.title),
      subtitle: Text(
        [
          if (at != null) zone.text(l10n, at),
          if (r.checkedInAt != null) l10n.attCheckedInAt(clockTime(r.checkedInAt!)),
          ?r.leaveType,
        ].join(' · '),
      ),
      trailing: status == null
          ? Text(l10n.myNotOnRoster, style: TextStyle(color: scheme.outline))
          : PaperTag(attStatusLabel(l10n, status), variant: statusTagVariant(status)),
    );
  }
}
