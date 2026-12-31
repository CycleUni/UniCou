import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/layout/breakpoints.dart';
import '../../core/network/api_client.dart';
import '../../core/realtime/course_changed.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/async_view.dart';
import '../../shared/widgets/empty_view.dart';
import '../../shared/widgets/skeleton.dart';
import '../stats/stats_models.dart' show formatRate;
import '../stats/stats_table.dart' show rateKey;
import 'attendance_csv.dart';
import 'attendance_models.dart';
import 'attendance_repository.dart';

final attendanceSummaryProvider = FutureProvider.autoDispose.family<AttendanceSummary, String>(
  (ref, cid) => ref.watch(attendanceRepositoryProvider).summary(cid),
  retry: noRetry,
);

/// The least time between two live re-reads of the summary (POLICY, docs/02-SDD.md 9.4.6): the totals are the costliest read of the tab.
const attendanceSummaryMinInterval = Duration(seconds: 10);

/// T-ATT-06 per-student totals over closed sheets (sortable), T-ATT-07 CSV export.
class AttendanceSummaryPage extends ConsumerStatefulWidget {
  const AttendanceSummaryPage({super.key, required this.courseId});
  final String courseId;

  @override
  ConsumerState<AttendanceSummaryPage> createState() => _AttendanceSummaryPageState();
}

class _AttendanceSummaryPageState extends ConsumerState<AttendanceSummaryPage> {
  int _sortColumn = 0;
  bool _ascending = true;
  bool _exporting = false;

  Future<void> _export() async {
    setState(() => _exporting = true);
    await saveAttendanceCsv(context, ref, widget.courseId);
    if (mounted) setState(() => _exporting = false);
  }

  List<SummaryRow> _sorted(List<SummaryRow> rows) {
    Comparable<Object> key(SummaryRow r) => switch (_sortColumn) {
      1 => r.onTime,
      2 => r.late,
      3 => r.absent,
      4 => r.leave,
      5 => rateKey(r.attendanceRate),
      _ => r.seatNo ?? 1 << 30,
    };
    final out = [...rows]..sort((a, b) => key(a).compareTo(key(b)));
    return _ascending ? out : out.reversed.toList();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final summary = ref.watch(attendanceSummaryProvider(widget.courseId));
    // A sheet closed or an override: totals are read again, at most once per [attendanceSummaryMinInterval].
    listenCourseChanged(
      ref,
      widget.courseId,
      'attendance',
      () => ref.invalidate(attendanceSummaryProvider(widget.courseId)),
      active: () => mounted,
      minInterval: attendanceSummaryMinInterval,
    );
    void sort(int i, bool asc) => setState(() {
      _sortColumn = i;
      _ascending = asc;
    });
    return UPage(
      title: Text(l10n.attSummary),
      actions: [
        UButton.quiet(
          key: const ValueKey('export-csv'),
          onPressed: _exporting ? null : _export,
          icon: AppIcons.download,
          label: Text(l10n.exportCsv),
        ),
      ],
      onRefresh: () => ref.refresh(attendanceSummaryProvider(widget.courseId).future),
      body: AsyncView(
        value: summary,
        loading: const SkeletonList(count: 6, itemHeight: 48),
        onRetry: () => ref.invalidate(attendanceSummaryProvider(widget.courseId)),
        describeError: ErrorCodeMapper.describe,
        isEmpty: (s) => s.closedSessions == 0,
        empty: EmptyView(key: const ValueKey('summary-empty'), icon: AppIcons.table, kind: EmptyKind.ended, message: l10n.attSummaryEmpty),
        data: (s) => PageInsets(
          width: PageWidth.table,
          padding: const EdgeInsets.all(16).clearOfBottom(context),
          builder: (context, padding) => ListView(
            padding: padding,
            children: [
              // Who was away on a given day, and correcting it, is on the sheets.
              UTextAction(
                text: Text(l10n.attClosedSessions(s.closedSessions)),
                action: UButton.quiet(
                  key: const ValueKey('attendance-records'),
                  onPressed: () => context.go('/courses/${widget.courseId}/attendance'),
                  label: Text(l10n.attRecordsLink),
                ),
              ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: UButton.secondary(
                  key: const ValueKey('attendance-table-open'),
                  onPressed: () => context.push('/courses/${widget.courseId}/attendance/table'),
                  icon: AppIcons.grid3x3,
                  label: Text(l10n.attTable),
                ),
              ),
              const SizedBox(height: 16),
              // UTable scrolls sideways by itself when names are long.
              UTable(
                key: const ValueKey('summary-table'),
                // Phones: tighter columns so the counts fit.
                columnSpacing: WindowSize.of(context).isCompact ? 20 : 56,
                horizontalMargin: WindowSize.of(context).isCompact ? 8 : 24,
                sortColumn: _sortColumn,
                sortAscending: _ascending,
                columns: [
                  UColumn(label: l10n.fieldDisplayName, onSort: sort, width: UColumn.studentWidth),
                  UColumn(label: l10n.attOnTime, numeric: true, onSort: sort),
                  UColumn(label: l10n.attLate, numeric: true, onSort: sort),
                  UColumn(label: l10n.attAbsent, numeric: true, onSort: sort),
                  UColumn(label: l10n.attLeave, numeric: true, onSort: sort),
                  UColumn(label: l10n.statsAttendanceRate, numeric: true, onSort: sort),
                ],
                rows: [
                  for (final r in _sorted(s.rows))
                    URowData(
                      cells: [
                        // Phones: a long name wraps, so the counts stay in sight.
                        ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: WindowSize.of(context).isCompact ? 120 : double.infinity),
                          child: Text([if (r.studentNo != null) r.studentNo!, r.displayName].join(' ')),
                        ),
                        Text('${r.onTime}'),
                        Text('${r.late}'),
                        Text('${r.absent}'),
                        Text('${r.leave}'),
                        Text(formatRate(r.attendanceRate)),
                      ],
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
