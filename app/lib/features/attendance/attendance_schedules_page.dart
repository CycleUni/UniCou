import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/network/api_client.dart' show noRetry;
import '../../core/realtime/away_from_list.dart';
import '../../core/realtime/course_changed.dart';
import '../../core/realtime/live_announce.dart';
import '../../core/theme/app_icons.dart';
import '../../core/time/course_zone.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/paging/paged.dart' as paged show Page;
import '../../shared/paging/paged.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/async_view.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../../shared/widgets/empty_view.dart';
import '../courses/courses_repository.dart' show courseArchivedProvider, courseZoneProvider;
import '../deleted/deleted_repository.dart' show DeletedKind;
import '../deleted/deleted_undo.dart';
import 'attendance_labels.dart';
import 'attendance_models.dart';
import 'attendance_repository.dart';
import 'create_schedule_dialog.dart';
import 'sheet_row.dart';

/// The course's schedules, patchable in place so delete / auto-open / create flip optimistically
/// without a whole-list re-read (a failure restores the previous rows).
final attendanceSchedulesProvider = AsyncNotifierProvider.autoDispose.family<AttendanceSchedulesNotifier, List<AttendanceSchedule>, String>(
  AttendanceSchedulesNotifier.new,
  retry: noRetry,
);

class AttendanceSchedulesNotifier extends AsyncNotifier<List<AttendanceSchedule>> {
  AttendanceSchedulesNotifier(this.courseId);
  final String courseId;

  @override
  Future<List<AttendanceSchedule>> build() => ref.watch(attendanceRepositoryProvider).schedules(courseId);

  void patch(AttendanceSchedule s) {
    final cur = state.value;
    if (cur == null) return;
    state = AsyncData([for (final x in cur) x.id == s.id ? s : x]);
  }

  void insert(AttendanceSchedule s) {
    final cur = state.value;
    if (cur == null || cur.any((x) => x.id == s.id)) return;
    state = AsyncData([...cur, s]);
  }

  void remove(String id) {
    final cur = state.value;
    if (cur == null) return;
    state = AsyncData([
      for (final x in cur)
        if (x.id != id) x,
    ]);
  }

  void restore(AttendanceSchedule s, int index) {
    final cur = state.value;
    if (cur == null || cur.any((x) => x.id == s.id)) return;
    state = AsyncData([...cur]..insert(index.clamp(0, cur.length), s));
  }
}

/// T-ATT-09 staff page: the course's schedules (create / list / delete). Each schedule's sheets appear in
/// the attendance history from a day before they open; all that are still to come are listed under the schedules.
class AttendanceSchedulesPage extends ConsumerStatefulWidget {
  const AttendanceSchedulesPage({super.key, required this.courseId});
  final String courseId;

  @override
  ConsumerState<AttendanceSchedulesPage> createState() => _AttendanceSchedulesPageState();
}

class _AttendanceSchedulesPageState extends ConsumerState<AttendanceSchedulesPage> {
  Object? _error;

  /// In-flight schedule ids (delete / auto-open), per entity: other rows stay usable.
  final Set<String> _busy = {};

  late final PagedController<AttendanceSheet> _upcoming = PagedController(
    (cursor) => cursor == null
        ? _ledger.during(_firstPage)
        : ref.read(attendanceRepositoryProvider).list(widget.courseId, cursor: cursor, upcoming: true),
  );
  late final HintLedger _ledger = HintLedger.of(context, widget.courseId);

  Future<paged.Page<AttendanceSheet>> _firstPage() => ref.read(attendanceRepositoryProvider).list(widget.courseId, upcoming: true);

  @override
  void initState() {
    super.initState();
    _upcoming.loadMore();
  }

  @override
  void dispose() {
    _upcoming.dispose();
    super.dispose();
  }

  Future<void> _openSheet(AttendanceSheet s) async {
    final away = AwayFromList(ref, widget.courseId, ledger: _ledger, scopes: const ['attendance']);
    await context.push('/courses/${widget.courseId}/attendance/${s.id}${s.mode == 'gps' ? '?mode=gps' : ''}');
    // A single sheet can be deleted there (a holiday).
    if (mounted && away.mayHaveChanged) unawaited(_upcoming.reload());
  }

  /// The sheets still to open, under the schedules; nothing while there are none.
  Widget _upcomingSection() => ListenableBuilder(
    listenable: _upcoming,
    builder: (context, _) {
      final l10n = AppLocalizations.of(context);
      if (_upcoming.items.isEmpty) return const SizedBox.shrink();
      return Column(
        key: const ValueKey('upcoming-sheets'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 12, bottom: 8),
            child: Semantics(header: true, child: Text(l10n.attScheduleUpcoming, style: Theme.of(context).textTheme.titleMedium)),
          ),
          for (final (i, s) in _upcoming.items.indexed)
            AttendanceSheetRow(courseId: widget.courseId, sheet: s, first: i == 0, onTap: () => _openSheet(s)),
          if (!_upcoming.done) ...[
            const SizedBox(height: 12),
            UWidePrimary(
              child: UButton.secondary(
                key: const ValueKey('upcoming-more'),
                onPressed: _upcoming.loading ? null : _upcoming.loadMore,
                label: Text(l10n.attUpcomingMore),
              ),
            ),
          ],
        ],
      );
    },
  );

  Future<void> _create() async {
    final l10n = AppLocalizations.of(context);
    final toast = UToaster.of(context);
    final created = await showCreateScheduleDialog(context, courseId: widget.courseId);
    if (created == null || !mounted) return;
    // Insert from the create response at once; no whole-list re-read.
    ref.read(attendanceSchedulesProvider(widget.courseId).notifier).insert(created);
    unawaited(_upcoming.reload());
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
    if (!ok || !mounted || _busy.contains(s.id)) return;
    // Optimistic delete: the row leaves at once, the request runs behind it, a failure
    // restores the row at its place with a toast.
    final notifier = ref.read(attendanceSchedulesProvider(widget.courseId).notifier);
    final index = ref.read(attendanceSchedulesProvider(widget.courseId)).value?.indexWhere((x) => x.id == s.id) ?? 0;
    setState(() {
      _busy.add(s.id);
      _error = null;
    });
    notifier.remove(s.id);
    final notice = DeletedNotice.of(context);
    unawaited(
      ref
          .read(attendanceRepositoryProvider)
          .deleteSchedule(s.id)
          .then((n) {
            notice.show(widget.courseId, DeletedKind.schedule, s.id, message: l10n.attScheduleDeleted(n));
            if (mounted) unawaited(_upcoming.reload());
          })
          .catchError((Object e) {
            notifier.restore(s, index);
            toast.showError(l10n, e);
            if (mounted) setState(() => _error = e);
          })
          .whenComplete(() {
            if (mounted) setState(() => _busy.remove(s.id));
          }),
    );
  }

  void _setAutoOpen(AttendanceSchedule s, bool on) {
    if (_busy.contains(s.id)) return;
    final l10n = AppLocalizations.of(context);
    final toast = UToaster.of(context);
    final notifier = ref.read(attendanceSchedulesProvider(widget.courseId).notifier);
    setState(() {
      _busy.add(s.id);
      _error = null;
    });
    // Optimistic flip; the server copy replaces the row, a failure rolls back with a toast.
    notifier.patch(s.copyWith(autoOpen: on));
    unawaited(
      ref
          .read(attendanceRepositoryProvider)
          .setScheduleAutoOpen(s.id, autoOpen: on)
          .then(notifier.patch)
          .catchError((Object e) {
            notifier.patch(s);
            toast.showError(l10n, e);
            if (mounted) setState(() => _error = e);
          })
          .whenComplete(() {
            if (mounted) setState(() => _busy.remove(s.id));
          }),
    );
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
        _upcoming.reload();
        announceListUpdated(context);
      },
      active: () => mounted,
      ledger: _ledger,
    );
    // The schedules themselves are patched from each answer, never read again after a save: every hint reads them.
    listenCourseChanged(
      ref,
      widget.courseId,
      'attendance',
      () => ref.invalidate(attendanceSchedulesProvider(widget.courseId)),
      active: () => mounted,
      readKey: 'schedules',
    );
    return UPage(
      title: Text(l10n.attSchedules),
      actions: [
        // With none yet the empty view has the button.
        if (!archived && !(schedules.value?.isEmpty ?? false))
          UButton.quiet(key: const ValueKey('new-schedule'), onPressed: _create, icon: AppIcons.plus, label: Text(l10n.attScheduleNew)),
      ],
      body: URefresh(
        onRefresh: () => Future.wait([ref.refresh(attendanceSchedulesProvider(widget.courseId).future), _upcoming.reload()]),
        child: UHeadBody(
          width: PageWidth.list,
          head: Column(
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
            ],
          ),
          slivers: [
            AsyncView<List<AttendanceSchedule>>.sliver(
              value: schedules,
              onRetry: () => ref.invalidate(attendanceSchedulesProvider(widget.courseId)),
              describeError: ErrorCodeMapper.describe,
              isEmpty: (list) => list.isEmpty,
              // D22: the first schedule is created from the empty state (an archived course offers none).
              empty: EmptyView(
                key: const ValueKey('schedules-empty'),
                icon: AppIcons.calendarSync,
                message: l10n.attSchedulesEmpty,
                action: archived
                    ? null
                    : UButton(
                        key: const ValueKey('schedules-empty-new'),
                        onPressed: _create,
                        icon: AppIcons.plus,
                        label: Text(l10n.attScheduleNew),
                      ),
              ),
              data: (list) => SliverPadding(
                key: const ValueKey('schedules'),
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                sliver: SliverList.builder(
                  itemCount: list.length + 1,
                  itemBuilder: (context, i) => i == list.length
                      ? _upcomingSection()
                      : _ScheduleCard(
                          zone: ref.watch(courseZoneProvider(widget.courseId)),
                          schedule: list[i],
                          onDelete: () => _delete(list[i]),
                          onAutoOpen: archived ? null : (v) => _setAutoOpen(list[i], v),
                        ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ScheduleCard extends StatelessWidget {
  const _ScheduleCard({required this.schedule, required this.zone, required this.onDelete, required this.onAutoOpen});
  final CourseZone zone;
  final AttendanceSchedule schedule;
  final VoidCallback onDelete;
  final ValueChanged<bool>? onAutoOpen;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final s = schedule;
    // The pattern is on the course's clock: say which where the device's is another.
    final time = zone.differs(s.nextOpenAt ?? DateTime.now().millisecondsSinceEpoch)
        ? l10n.zoneTimeIn(s.timeOfDay, (CourseZone.named(s.timezone) ?? zone).city(l10n))
        : s.timeOfDay;
    final days = [
      for (final d in weekdayOrder)
        if (s.weekdays.contains(d)) weekdayLabel(l10n, d),
    ].join(', ');
    return UObjectCard(
      key: ValueKey('schedule-${s.id}'),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(16, 0, 4, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(padding: const EdgeInsets.only(top: 12, right: 12), child: Icon(s.mode == 'gps' ? AppIcons.mapPin : AppIcons.userCheck)),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 12),
                Text(
                  '${l10n.attScheduleWeekdays}${l10n.localeName.startsWith('zh') ? '' : ' '}$days $time',
                  style: theme.textTheme.titleMedium,
                ),
                Text('${s.startDate} – ${s.endDate} · ${attModeLabel(l10n, s.mode)}'),
                Text(
                  [
                    l10n.attScheduleWindow(s.onTimeMin, s.lateMin),
                    if (s.mode == 'gps' && s.radiusM != null) l10n.attRadius(s.radiusM!),
                  ].join(' · '),
                  style: theme.textTheme.bodyMedium,
                ),
                const SizedBox(height: 4),
                Text(l10n.attScheduleCounts(s.scheduled, s.started, s.cancelled), style: theme.textTheme.bodySmall),
                if (s.autoOpen && s.nextOpenAt != null)
                  Text(
                    l10n.attScheduleNext(zone.text(l10n, s.nextOpenAt!)),
                    style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.primary),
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
    );
  }
}
