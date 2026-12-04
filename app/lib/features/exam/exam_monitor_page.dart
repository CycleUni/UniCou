import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/realtime/live_state.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/paper/paper.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/error_view.dart';
import '../attendance/attendance_labels.dart' show clockTime;
import 'exam_monitor.dart';
import 'exam_repository.dart';

/// The proctoring log of one exam (T-EXAM-09): re-read whenever the live channel pushes a stored event, so
/// the console and the page stay current; after the exam closes it is a plain read.
final examMonitorProvider = FutureProvider.autoDispose.family<MonitorView, ({String courseId, String activityId})>((ref, k) {
  ref.watch(liveProvider(k.courseId).select((s) => s.monitor[k.activityId]?.rev ?? 0));
  return ref.watch(examRepositoryProvider).monitor(k.activityId);
});

/// "12 秒" / "1 分 5 秒".
String monitorDuration(AppLocalizations l10n, int ms) {
  final total = (ms / 1000).round();
  return total < 60 ? l10n.examMonitorSeconds(total) : l10n.examMonitorMinutes(total ~/ 60, total % 60);
}

/// One line for a feed event: who and what.
String monitorEventText(AppLocalizations l10n, MonitorEvent e) =>
    e.isMultiDevice ? l10n.examMonitorMultiDevice(e.deviceCount ?? 2) : l10n.examMonitorLeft(monitorDuration(l10n, e.durationMs ?? 0));

String _who(MonitorEvent e) => [if (e.seatNo != null) '${e.seatNo}', e.displayName].join(' ');

/// Console line of an exam being written (T-EXAM-09): who is off the paper right now, suspicious leaves so
/// far, the newest event, and the way to the full log. Staff only.
class ExamMonitorSummary extends ConsumerWidget {
  const ExamMonitorSummary({super.key, required this.courseId, required this.activityId});
  final String courseId;
  final String activityId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final c = context.appColors;
    final live = ref.watch(liveProvider(courseId).select((s) => s.monitor[activityId])) ?? const LiveMonitor();
    final view = ref.watch(examMonitorProvider((courseId: courseId, activityId: activityId))).value;
    final latest = live.latest ?? (view == null || view.events.isEmpty ? null : view.events.first);
    return UCard(
      key: const ValueKey('exam-monitor-summary'),
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Wrap(
        spacing: 12,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(AppIcons.eye, size: 16, color: theme.colorScheme.onSurfaceVariant),
              const SizedBox(width: 6),
              Text(l10n.examMonitorTitle, style: theme.textTheme.labelLarge),
            ],
          ),
          Text(
            l10n.examMonitorAwayNow(live.away.length),
            key: const ValueKey('exam-monitor-away-count'),
            style: live.away.isEmpty ? null : theme.textTheme.bodyMedium?.copyWith(color: c.caution, fontWeight: FontWeight.w600),
          ),
          if (view != null)
            Text(
              l10n.examMonitorSuspiciousTotal(view.suspiciousTotal),
              key: const ValueKey('exam-monitor-suspicious-count'),
              style: view.suspiciousTotal == 0 ? null : theme.textTheme.bodyMedium?.copyWith(color: c.danger),
            ),
          if (latest != null)
            Text(
              l10n.examMonitorLatest('${_who(latest)} ${monitorEventText(l10n, latest)}'),
              key: const ValueKey('exam-monitor-latest'),
              style: theme.textTheme.bodySmall,
            ),
          UButton.quiet(
            key: const ValueKey('exam-monitor-open'),
            onPressed: () => context.push('/courses/$courseId/activities/$activityId/monitor'),
            icon: AppIcons.chevronRight,
            label: Text(l10n.examMonitorTitle),
          ),
        ],
      ),
    );
  }
}

/// T-EXAM-09 作答監控 (`/courses/{cid}/activities/{aid}/monitor`): live while the exam is open, the same log
/// afterwards (from the console, the exam statistics page and the staff actions of a settled exam).
class ExamMonitorPage extends ConsumerWidget {
  const ExamMonitorPage({super.key, required this.courseId, required this.activityId});
  final String courseId;
  final String activityId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final key = (courseId: courseId, activityId: activityId);
    return UPage(
      title: Text(l10n.examMonitorTitle),
      actions: [
        UIconButton(
          key: const ValueKey('exam-monitor-refresh'),
          tooltip: l10n.reload,
          onPressed: () => ref.invalidate(examMonitorProvider(key)),
          icon: AppIcons.refreshCw,
        ),
      ],
      body: ExamMonitorPanel(courseId: courseId, activityId: activityId),
    );
  }
}

enum _Tab { feed, students }

/// The log itself: totals, who is away now (open exams), then the feed or the per-student table.
class ExamMonitorPanel extends ConsumerStatefulWidget {
  const ExamMonitorPanel({super.key, required this.courseId, required this.activityId});
  final String courseId;
  final String activityId;

  @override
  ConsumerState<ExamMonitorPanel> createState() => _ExamMonitorPanelState();
}

class _ExamMonitorPanelState extends ConsumerState<ExamMonitorPanel> {
  _Tab _tab = _Tab.feed;

  /// Column of the student table and direction; default: most suspicious first.
  int _sortColumn = 3;
  bool _ascending = false;

  ({String courseId, String activityId}) get _key => (courseId: widget.courseId, activityId: widget.activityId);

  List<MonitorStudent> _sorted(List<MonitorStudent> list) {
    int bySeat(MonitorStudent a, MonitorStudent b) => (a.seatNo ?? 1 << 30).compareTo(b.seatNo ?? 1 << 30);
    int cmp(MonitorStudent a, MonitorStudent b) => switch (_sortColumn) {
      0 => bySeat(a, b),
      1 => a.displayName.compareTo(b.displayName),
      2 => a.leaveCount.compareTo(b.leaveCount),
      3 => a.suspiciousCount.compareTo(b.suspiciousCount),
      4 => a.awayMs.compareTo(b.awayMs),
      _ => a.deviceCount.compareTo(b.deviceCount),
    };
    return [...list]..sort((a, b) {
      final r = _ascending ? cmp(a, b) : cmp(b, a);
      return r != 0 ? r : bySeat(a, b);
    });
  }

  void _sort(int column, bool ascending) => setState(() {
    _sortColumn = column;
    _ascending = ascending;
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final c = context.appColors;
    final async = ref.watch(examMonitorProvider(_key));
    final live = ref.watch(liveProvider(widget.courseId).select((s) => s.monitor[widget.activityId])) ?? const LiveMonitor();
    final v = async.value;
    if (v == null) {
      return async.hasError
          ? ErrorView(error: async.error!, describe: ErrorCodeMapper.describe, onRetry: () => ref.invalidate(examMonitorProvider(_key)))
          : const ULoading();
    }
    final open = v.status == 'open';
    final multi = v.students.where((s) => s.multiDevice).length;
    final students = _sorted(v.students);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 960),
        child: ListView(
          key: const ValueKey('exam-monitor-panel'),
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              l10n.examMonitorRecordOnly(v.suspiciousAfterMs ~/ 1000),
              key: const ValueKey('exam-monitor-rule'),
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (open) PaperTag(l10n.examMonitorAwayNow(live.away.length), key: const ValueKey('exam-monitor-tag-away')),
                PaperTag(
                  l10n.examMonitorSuspiciousTotal(v.suspiciousTotal),
                  key: const ValueKey('exam-monitor-tag-suspicious'),
                  variant: v.suspiciousTotal > 0 ? PaperTagVariant.brick : PaperTagVariant.normal,
                ),
                PaperTag(l10n.examMonitorStudentsRecorded(v.students.length), key: const ValueKey('exam-monitor-tag-students')),
                PaperTag(
                  l10n.examMonitorMultiDeviceStudents(multi),
                  key: const ValueKey('exam-monitor-tag-multi'),
                  variant: multi > 0 ? PaperTagVariant.brick : PaperTagVariant.normal,
                ),
              ],
            ),
            if (open && live.away.isNotEmpty) ...[
              const SizedBox(height: 12),
              Wrap(
                key: const ValueKey('exam-monitor-away'),
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final e in live.away.entries)
                    UChip(
                      key: ValueKey('exam-monitor-away-${e.key}'),
                      label: '${l10n.examMonitorAwayLabel} · ${e.value}',
                      icon: AppIcons.eyeOff,
                    ),
                ],
              ),
            ],
            const SizedBox(height: 16),
            USegmented<_Tab>(
              key: const ValueKey('exam-monitor-tabs'),
              segments: [
                USegment(value: _Tab.feed, label: l10n.examMonitorFeed, key: const ValueKey('exam-monitor-tab-feed')),
                USegment(value: _Tab.students, label: l10n.examMonitorByStudent, key: const ValueKey('exam-monitor-tab-students')),
              ],
              selected: _tab,
              onChanged: (t) => setState(() => _tab = t),
            ),
            const SizedBox(height: 12),
            if (v.events.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Text(l10n.examMonitorEmpty, key: const ValueKey('exam-monitor-empty'), textAlign: TextAlign.center),
              )
            else if (_tab == _Tab.feed) ...[
              for (final e in v.events)
                URow(
                  key: ValueKey('exam-monitor-event-${e.id}'),
                  padding: EdgeInsets.zero,
                  leading: Icon(
                    e.isMultiDevice ? AppIcons.monitorSmartphone : AppIcons.eyeOff,
                    color: e.suspicious || e.isMultiDevice ? c.danger : theme.colorScheme.onSurfaceVariant,
                  ),
                  title: Text([_who(e), if (e.studentNo != null) e.studentNo!].join(' ')),
                  subtitle: Text(
                    [
                      monitorEventText(l10n, e),
                      if (e.leftAt != null) l10n.examMonitorDeviceTime('${clockTime(e.leftAt!)}–${clockTime(e.returnedAt ?? e.leftAt!)}'),
                    ].join(' · '),
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (e.suspicious || e.isMultiDevice) ...[
                        PaperTag(l10n.examMonitorSuspicious, variant: PaperTagVariant.brick, key: ValueKey('exam-monitor-flag-${e.id}')),
                        const SizedBox(width: 8),
                      ],
                      Text(clockTime(e.receivedAt), style: theme.textTheme.bodySmall),
                    ],
                  ),
                ),
              if (v.truncated)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(l10n.examMonitorTruncated(v.events.length), style: theme.textTheme.bodySmall),
                ),
            ] else
              UTable(
                key: const ValueKey('exam-monitor-students'),
                sortColumn: _sortColumn,
                sortAscending: _ascending,
                columns: [
                  UColumn(label: l10n.examSeat, onSort: _sort),
                  UColumn(label: l10n.examStudent, onSort: _sort),
                  UColumn(label: l10n.examMonitorColLeaves, numeric: true, onSort: _sort),
                  UColumn(label: l10n.examMonitorColSuspicious, numeric: true, onSort: _sort),
                  UColumn(label: l10n.examMonitorColAway, numeric: true, onSort: _sort),
                  UColumn(label: l10n.examMonitorColDevices, numeric: true, onSort: _sort),
                ],
                rows: [
                  for (final s in students)
                    URowData(
                      key: ValueKey('exam-monitor-student-${s.userId}'),
                      highlight: s.suspiciousCount > 0 || s.multiDevice,
                      cells: [
                        Text(s.seatNo?.toString() ?? '–'),
                        Text([s.displayName, if (s.studentNo != null) s.studentNo!].join(' ')),
                        Text('${s.leaveCount}'),
                        Text('${s.suspiciousCount}', key: ValueKey('exam-monitor-student-${s.userId}-suspicious')),
                        Text(monitorDuration(l10n, s.awayMs), key: ValueKey('exam-monitor-student-${s.userId}-away')),
                        Text(s.deviceCount == 0 ? '–' : '${s.deviceCount}'),
                      ],
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
