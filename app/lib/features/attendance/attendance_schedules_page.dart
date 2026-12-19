import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/realtime/course_changed.dart';
import '../../core/realtime/live_announce.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/async_view.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../../shared/widgets/empty_view.dart';
import '../courses/courses_repository.dart' show courseArchivedProvider;
import 'attendance_labels.dart';
import 'attendance_models.dart';
import 'attendance_repository.dart';
import 'create_schedule_dialog.dart';

final attendanceSchedulesProvider = FutureProvider.autoDispose.family<List<AttendanceSchedule>, String>(
  (ref, cid) => ref.watch(attendanceRepositoryProvider).schedules(cid),
);

/// T-ATT-09 staff page: the course's schedules (create / list / delete). Each schedule's sheets appear in
/// the attendance history as `scheduled` until the backend cron opens them.
class AttendanceSchedulesPage extends ConsumerStatefulWidget {
  const AttendanceSchedulesPage({super.key, required this.courseId});
  final String courseId;

  @override
  ConsumerState<AttendanceSchedulesPage> createState() => _AttendanceSchedulesPageState();
}

class _AttendanceSchedulesPageState extends ConsumerState<AttendanceSchedulesPage> {
  Object? _error;

  Future<void> _create() async {
    final l10n = AppLocalizations.of(context);
    final toast = UToaster.of(context);
    final created = await showCreateScheduleDialog(context, courseId: widget.courseId);
    if (created == null || !mounted) return;
    ref.invalidate(attendanceSchedulesProvider(widget.courseId));
    toast.show(l10n.attScheduleCreated(created.createdSessions ?? created.scheduled));
  }

  Future<void> _delete(AttendanceSchedule s) async {
    final l10n = AppLocalizations.of(context);
    final toast = UToaster.of(context);
    final ok = await confirm(
      context,
      title: l10n.attScheduleDelete,
      message: l10n.attScheduleDeleteConfirm,
      confirmLabel: l10n.delete,
      destructive: true,
    );
    if (!ok || !mounted) return;
    setState(() => _error = null);
    try {
      final n = await ref.read(attendanceRepositoryProvider).deleteSchedule(s.id);
      if (!mounted) return;
      ref.invalidate(attendanceSchedulesProvider(widget.courseId));
      toast.show(l10n.attScheduleDeleted(n));
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _setAutoOpen(AttendanceSchedule s, bool on) async {
    setState(() => _error = null);
    try {
      await ref.read(attendanceRepositoryProvider).setScheduleAutoOpen(s.id, autoOpen: on);
      if (mounted) ref.invalidate(attendanceSchedulesProvider(widget.courseId));
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final archived = ref.watch(courseArchivedProvider(widget.courseId));
    final schedules = ref.watch(attendanceSchedulesProvider(widget.courseId));
    listenCourseChanged(
      ref,
      widget.courseId,
      'attendance',
      () {
        ref.invalidate(attendanceSchedulesProvider(widget.courseId));
        announceListUpdated(context);
      },
      active: () => mounted,
    );
    return UPage(
      title: Text(l10n.attSchedules),
      actions: [
        if (!archived)
          UButton.quiet(key: const ValueKey('new-schedule'), onPressed: _create, icon: AppIcons.plus, label: Text(l10n.attScheduleNew)),
      ],
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text(l10n.attSchedulesHint, style: Theme.of(context).textTheme.bodyMedium),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: ErrorBanner(error: _error),
            ),
          Expanded(
            child: URefresh(
              onRefresh: () => ref.refresh(attendanceSchedulesProvider(widget.courseId).future),
              child: AsyncView<List<AttendanceSchedule>>(
                value: schedules,
                onRetry: () => ref.invalidate(attendanceSchedulesProvider(widget.courseId)),
                describeError: ErrorCodeMapper.describe,
                isEmpty: (list) => list.isEmpty,
                empty: EmptyView(key: const ValueKey('schedules-empty'), icon: AppIcons.calendarSync, message: l10n.attSchedulesEmpty),
                data: (list) => ListView.builder(
                  key: const ValueKey('schedules'),
                  padding: const EdgeInsets.only(top: 8, bottom: 96),
                  itemCount: list.length,
                  itemBuilder: (context, i) => _ScheduleCard(
                    schedule: list[i],
                    onDelete: () => _delete(list[i]),
                    onAutoOpen: archived ? null : (v) => _setAutoOpen(list[i], v),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ScheduleCard extends StatelessWidget {
  const _ScheduleCard({required this.schedule, required this.onDelete, required this.onAutoOpen});
  final AttendanceSchedule schedule;
  final VoidCallback onDelete;
  final ValueChanged<bool>? onAutoOpen;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final s = schedule;
    final days = [
      for (final d in weekdayOrder)
        if (s.weekdays.contains(d)) weekdayLabel(l10n, d),
    ].join('、');
    // One line of the ruled page: hairline underneath, no card.
    return DecoratedBox(
      key: ValueKey('schedule-${s.id}'),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: context.appColors.line, width: context.ruleWidth),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(padding: const EdgeInsets.only(top: 2, right: 12), child: Icon(s.mode == 'gps' ? AppIcons.mapPin : AppIcons.zap)),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${l10n.attScheduleWeekdays}$days ${s.timeOfDay}', style: theme.textTheme.titleMedium),
                  Text('${s.startDate} ～ ${s.endDate} · ${attModeLabel(l10n, s.mode)}'),
                  Text(
                    [
                      l10n.attScheduleWindow(s.onTimeMin, s.lateMin),
                      if (s.mode == 'gps' && s.radiusM != null) l10n.attRadius(s.radiusM!),
                    ].join(' · '),
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 4),
                  Text(l10n.attScheduleCounts(s.scheduled, s.started, s.cancelled), style: theme.textTheme.bodySmall),
                  if (s.autoOpen && s.nextOpenAt != null)
                    Text(
                      l10n.attScheduleNext(dateTime(s.nextOpenAt!)),
                      style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.primary),
                    ),
                  USwitchRow(
                    key: ValueKey('auto-open-${s.id}'),
                    padding: EdgeInsets.zero,
                    value: s.autoOpen,
                    onChanged: onAutoOpen,
                    title: Text(l10n.attScheduleAutoOpen),
                  ),
                ],
              ),
            ),
            UIconButton(
              key: ValueKey('delete-schedule-${s.id}'),
              tooltip: l10n.attScheduleDelete,
              icon: AppIcons.trash2,
              onPressed: onDelete,
            ),
          ],
        ),
      ),
    );
  }
}
