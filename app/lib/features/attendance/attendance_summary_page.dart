import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/layout/breakpoints.dart';
import '../../core/network/api_client.dart';
import '../../core/platform/file_saver.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/widgets/async_view.dart';
import '../../shared/widgets/empty_view.dart';
import '../../shared/widgets/skeleton.dart';
import 'attendance_models.dart';
import 'attendance_repository.dart';

final attendanceSummaryProvider = FutureProvider.autoDispose.family<AttendanceSummary, String>(
  (ref, cid) => ref.watch(attendanceRepositoryProvider).summary(cid),
  retry: noRetry,
);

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
    final l10n = AppLocalizations.of(context);
    setState(() => _exporting = true);
    try {
      final bytes = await ref.read(attendanceRepositoryProvider).exportCsv(widget.courseId);
      await ref.read(fileSaverProvider)('attendance-${widget.courseId}.csv', bytes, 'text/csv');
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.exportSaved)));
    } on Object catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(ErrorCodeMapper.describe(context, e))));
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  List<SummaryRow> _sorted(List<SummaryRow> rows) {
    Comparable<Object> key(SummaryRow r) => switch (_sortColumn) {
      1 => r.onTime,
      2 => r.late,
      3 => r.absent,
      4 => r.leave,
      _ => r.seatNo ?? 1 << 30,
    };
    final out = [...rows]..sort((a, b) => key(a).compareTo(key(b)));
    return _ascending ? out : out.reversed.toList();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final summary = ref.watch(attendanceSummaryProvider(widget.courseId));
    void sort(int i, bool asc) => setState(() {
      _sortColumn = i;
      _ascending = asc;
    });
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.attSummary),
        actions: [
          TextButton.icon(
            key: const ValueKey('export-csv'),
            onPressed: _exporting ? null : _export,
            icon: const Icon(Icons.download),
            label: Text(l10n.exportCsv),
          ),
        ],
      ),
      body: AsyncView(
        value: summary,
        loading: const SkeletonList(count: 6, itemHeight: 48),
        onRetry: () => ref.invalidate(attendanceSummaryProvider(widget.courseId)),
        describeError: ErrorCodeMapper.describe,
        isEmpty: (s) => s.closedSessions == 0,
        empty: EmptyView(key: const ValueKey('summary-empty'), icon: Icons.table_chart_outlined, message: l10n.attSummaryEmpty),
        data: (s) => ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(l10n.attClosedSessions(s.closedSessions)),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                key: const ValueKey('summary-table'),
                // Phones: tighter columns so all five fit (it still scrolls sideways when names are long).
                columnSpacing: WindowSize.of(context).isCompact ? 20 : 56,
                horizontalMargin: WindowSize.of(context).isCompact ? 8 : 24,
                sortColumnIndex: _sortColumn,
                sortAscending: _ascending,
                columns: [
                  DataColumn(label: Text(l10n.fieldDisplayName), onSort: sort),
                  DataColumn(label: Text(l10n.attOnTime), numeric: true, onSort: sort),
                  DataColumn(label: Text(l10n.attLate), numeric: true, onSort: sort),
                  DataColumn(label: Text(l10n.attAbsent), numeric: true, onSort: sort),
                  DataColumn(label: Text(l10n.attLeave), numeric: true, onSort: sort),
                ],
                rows: [
                  for (final r in _sorted(s.rows))
                    DataRow(
                      cells: [
                        DataCell(Text([if (r.studentNo != null) r.studentNo!, r.displayName].join(' '))),
                        DataCell(Text('${r.onTime}')),
                        DataCell(Text('${r.late}')),
                        DataCell(Text('${r.absent}')),
                        DataCell(Text('${r.leave}')),
                      ],
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
