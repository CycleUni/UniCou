import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/layout/breakpoints.dart';
import '../../core/network/api_client.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/theme/app_icons.dart';
import '../../core/time/course_zone.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_card.dart';
import '../../shared/paper/paper.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../../shared/widgets/error_view.dart';
import '../../shared/widgets/page_column.dart';
import '../activities/activities_repository.dart';
import '../activities/activity_models.dart';
import '../activities/activity_page_nav.dart';
import '../courses/courses_repository.dart' show courseZoneProvider;
import '../roster/roster_repository.dart';
import 'exam_models.dart';
import 'exam_repository.dart';

/// Which exam (course for the live channel, activity for the API).
typedef ExamKey = ({String courseId, String activityId});

/// T-EXAM-14 `GET /activities/{aid}/windows`: read again when the live channel says a window changed (`exam.window`)
/// or the exam moved (`activity.updated`: class period over, make-up open, closed).
final examWindowsProvider = AsyncNotifierProvider.autoDispose.family<ExamWindowsNotifier, ExamWindowsView, ExamKey>(
  ExamWindowsNotifier.new,
  retry: noRetry,
);

class ExamWindowsNotifier extends AsyncNotifier<ExamWindowsView> {
  ExamWindowsNotifier(this.key);
  final ExamKey key;

  /// Windows removed optimistically whose delete has not been confirmed by a server read yet:
  /// a live-triggered re-read mid-delete must not resurrect the row.
  final Set<String> _removed = {};

  @override
  Future<ExamWindowsView> build() async {
    final live = liveProvider(key.courseId);
    ref.watch(live.select((s) => s.examWindows[key.activityId]?.serial));
    ref.watch(live.select((s) => s.activities[key.activityId]?.phase));
    final view = await ref.watch(examRepositoryProvider).windows(key.activityId);
    _removed.removeWhere((id) => view.of(id) == null);
    if (_removed.isEmpty) return view;
    final results = [
      for (final w in view.results)
        if (!_removed.contains(w.userId)) w,
    ];
    return view.copyWith(results: results, pendingCount: results.where((w) => w.active && w.pending).length);
  }

  void removeWindow(ExamWindow w) {
    _removed.add(w.userId);
    final cur = state.value;
    if (cur == null) return;
    final results = [
      for (final x in cur.results)
        if (x.userId != w.userId) x,
    ];
    state = AsyncData(cur.copyWith(results: results, pendingCount: results.where((x) => x.active && x.pending).length));
  }

  void restoreWindow(ExamWindow w) {
    _removed.remove(w.userId);
    final cur = state.value;
    if (cur == null || cur.of(w.userId) != null) return;
    final results = [...cur.results, w];
    state = AsyncData(cur.copyWith(results: results, pendingCount: results.where((x) => x.active && x.pending).length));
  }
}

/// The exam the windows belong to (title, duration for the multiplier, status).
final _examActivityProvider = FutureProvider.autoDispose.family<Activity, String>(
  (ref, aid) => ref.watch(activitiesRepositoryProvider).get(aid),
  retry: noRetry,
);

/// Every active student of the course (all roster pages), for picking who gets a window.
final _courseStudentsProvider = FutureProvider.autoDispose.family<List<Member>, String>((ref, cid) async {
  return _allStudents(ref.watch(rosterRepositoryProvider), cid);
}, retry: noRetry);

String _memberName(Member m) => [if (m.seatNo != null) '${m.seatNo}', m.displayName].join(' ');

Future<List<Member>> _allStudents(RosterRepository repo, String cid) async {
  final all = <Member>[];
  String? cursor;
  do {
    final page = await repo.members(cid, cursor: cursor, limit: 100);
    all.addAll(page.items);
    cursor = page.nextCursor;
  } while (cursor != null);
  return all;
}

/// Most students one bulk request takes (`EXAM_WINDOWS_BULK_MAX`).
const examWindowsBulkMax = 200;

/// How long each student has and when the exam ends at the latest, of an exam whose time counts from the start.
String examOwnTimeText(
  AppLocalizations l10n,
  CourseZone zone, {
  required int? durationSec,
  required int? latestEndAt,
  bool withCourse = true,
}) => [
  durationSec == null ? l10n.actNoLimit : l10n.examTeachEach(examLengthText(l10n, durationSec)),
  if (latestEndAt != null) l10n.examTeachLatestEnd(withCourse ? zone.shortText(l10n, latestEndAt) : zone.shortDateTime(latestEndAt)),
].join(' · ');

/// When a scheduled exam whose time counts from the start ends for everyone: its latest end or the scheduled close,
/// whichever is earlier. Null: none, or the time counts for the class.
int? examClassEndOf(Activity a) {
  if (!a.isExam || !(a.exam?.isPersonal ?? false)) return null;
  final ends = [?a.exam?.latestEndAt, ?a.scheduledCloseAt];
  return ends.isEmpty ? null : ends.reduce(math.min);
}

/// Localized extension / make-up summary line (shown in [ExamWindowsPanel] under its zone note, so without the course's time).
String examWindowSummary(AppLocalizations l10n, ExamWindow w, CourseZone zone) => [
  if (w.extraSec != null) l10n.examWindowExtraText((w.extraSec! / 60).ceil()),
  if (w.multiplierPct != null) l10n.examWindowMultiplierText(w.multiplierPct!),
  if (w.hasMakeup) l10n.examWindowMakeupText('${zone.shortDateTime(w.makeupStartsAt!)}–${zone.clock(w.makeupEndsAt!)}'),
].join(' · ');

String examWindowReasonLabel(AppLocalizations l10n, String reason) => switch (reason) {
  'accommodation' => l10n.examWindowReasonAccommodation,
  'leave' => l10n.examWindowReasonLeave,
  _ => l10n.examWindowReasonOther,
};

/// Where the student stands now (`class` / `extended` / `makeup` / `pending` / `ended`). [personal]: the time counts from
/// each student's own start, so there is no class period to be in.
String examWindowNowLabel(AppLocalizations l10n, ExamWindow w, CourseZone zone, {bool personal = false}) {
  if (!w.active) return l10n.examWindowInactive;
  if (personal && w.state == 'class') {
    final status = examSubmissionStatusLabel(l10n, w.submissionStatus);
    return w.submissionStatus == 'in_progress' && w.myEndsAt != null
        ? '$status ${l10n.examWindowEndsAt(zone.shortDateTime(w.myEndsAt!))}'
        : status;
  }
  final label = switch (w.state) {
    'extended' => l10n.examWindowStateExtended,
    'makeup' => l10n.examWindowStateMakeup,
    'pending' => l10n.examWindowStatePending,
    'ended' => l10n.examWindowStateEnded,
    _ => l10n.examWindowStateClass,
  };
  final end = w.myEndsAt;
  return end != null && (w.state == 'extended' || w.state == 'makeup') ? '$label ${l10n.examWindowEndsAt(zone.shortDateTime(end))}' : label;
}

/// A short list of who and why (errors that name students, stopping with extra time, reset with windows to come).
class ExamWindowNames extends StatelessWidget {
  const ExamWindowNames({super.key, required this.message, required this.names, this.latestEndAt, this.zone, this.note})
    : assert(latestEndAt == null || zone != null);
  final String message;
  final List<String> names;
  final int? latestEndAt;
  final CourseZone? zone;

  /// Small, under the names.
  final String? note;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(message),
        if (names.isNotEmpty) ...[
          const SizedBox(height: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 240),
            child: SingleChildScrollView(
              child: Wrap(
                key: const ValueKey('exam-window-names'),
                spacing: 6,
                runSpacing: 6,
                children: [for (final n in names) UChip(label: n, icon: AppIcons.user)],
              ),
            ),
          ),
        ],
        if (note != null) ...[const SizedBox(height: 4), Text(note!, style: Theme.of(context).textTheme.bodySmall)],
        if (latestEndAt != null) ...[
          const SizedBox(height: 8),
          Text(
            l10n.examWindowsLatestEnd(zone!.text(l10n, latestEndAt!)),
            key: const ValueKey('exam-window-latest'),
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ],
      ],
    );
  }
}

/// Names of [ids] from the exam's windows (seat and name), else [known], else the roster of [courseId], else the id.
Future<List<String>> examWindowNamesOf(
  WidgetRef ref,
  String activityId,
  List<String> ids, {
  Map<String, String> known = const {},
  String? courseId,
}) async {
  final roster = ref.read(rosterRepositoryProvider);
  ExamWindowsView? view;
  try {
    view = await ref.read(examRepositoryProvider).windows(activityId);
  } on Object {
    view = null;
  }
  final names = {
    ...known,
    for (final id in ids)
      if (view?.of(id) case final w?) id: w.name,
  };
  // A student without a window is known only to the roster.
  if (courseId != null && !ids.every(names.containsKey)) {
    try {
      for (final m in await _allStudents(roster, courseId)) {
        names.putIfAbsent(m.userId, () => _memberName(m));
      }
    } on Object {
      // The ids stand in for the names.
    }
  }
  return [for (final id in ids) names[id] ?? id];
}

/// Codes of the windows API that name students (SDD §22.32.12).
const examWindowNameCodes = {
  'exam.errWindowsPending',
  'exam.errEverRevealed',
  'exam.errAlreadySubmitted',
  'exam.errWindowExpired',
  'exam.errNotStudent',
};

/// Shows an error that names students (who, and until when) in a dialog. False when [error] is not one of them.
Future<bool> explainExamWindowError(
  BuildContext context,
  WidgetRef ref,
  String activityId,
  Object error, {
  String? title,
  String? message,
  Map<String, String> known = const {},
  String? courseId,
}) async {
  final e = ApiClient.errorOf(error);
  if (!examWindowNameCodes.contains(e.code)) return false;
  final l10n = AppLocalizations.of(context);
  final zone = courseId == null ? CourseZone.of(null) : ref.read(courseZoneProvider(courseId));
  final ids = [
    for (final u in (e.extra['user_ids'] is List ? e.extra['user_ids'] as List<dynamic> : const <Object>[])) '$u',
    if (e.extra['user_id'] is String) e.extra['user_id'] as String,
  ];
  final names = ids.isEmpty ? const <String>[] : await examWindowNamesOf(ref, activityId, ids, known: known, courseId: courseId);
  if (!context.mounted) return true;
  await showUDialog<void>(
    context: context,
    builder: (context) => UDialog(
      key: const ValueKey('exam-window-error'),
      title: Text(title ?? l10n.examWindowsNamesTitle),
      content: ExamWindowNames(
        message: message ?? ErrorCodeMapper.message(l10n, e.code),
        names: names,
        latestEndAt: (e.extra['latest_end_at'] as num?)?.toInt(),
        zone: zone,
      ),
      actions: [UButton(onPressed: () => Navigator.of(context).pop(), label: Text(l10n.close))],
    ),
  );
  return true;
}

/// What "stop" does to an exam (SDD §22.32.4), decided BEFORE any settlement is marked: with
/// students on extra time it asks whether to end only the class period (they go on) or everyone
/// (confirmed); once the class period is over only "everyone" is left. Returns the `force` flag
/// for the close, or null when canceled. The caller then stops through
/// `LiveController.stopEntity` (non-blocking), never by closing directly here.
///
/// [personal]: the time counts from each student's own start. Ending then cuts off everyone still writing, and extra
/// time runs from now: the holders are named with the end they get, reckoned from [nowMs] and [durationSec].
Future<bool?> decideExamStop(
  BuildContext context,
  WidgetRef ref,
  String activityId, {
  required String courseId,
  bool personal = false,
  int? durationSec,
  int? nowMs,
}) async {
  final l10n = AppLocalizations.of(context);
  final zone = ref.read(courseZoneProvider(courseId));
  ExamWindowsView? view;
  try {
    view = await ref.read(examRepositoryProvider).windows(activityId);
  } on Object {
    view = null; // The server still decides: a plain close ends the class period only.
  }
  if (!context.mounted) return null;
  final holders = view?.extensionHolders ?? const <ExamWindow>[];
  if (view?.generalEndedAt != null) {
    final ok = await confirm(
      context,
      title: l10n.examStopTitle,
      message: l10n.examStopForceOnly,
      confirmLabel: l10n.examStopEveryone,
      destructive: true,
    );
    return ok ? true : null;
  }
  if (holders.isEmpty) {
    final ok = await confirm(
      context,
      title: l10n.examStopTitle,
      message: personal ? l10n.examTeachStopConfirm : l10n.examStopConfirm,
      confirmLabel: l10n.examStopTitle,
      destructive: true,
    );
    return ok ? false : null;
  }
  int? endOf(ExamWindow w) {
    if (!personal) return w.myEndsAt;
    final extra = w.extraSec ?? (durationSec == null ? 0 : durationSec * ((w.multiplierPct ?? 100) - 100) ~/ 100);
    final end = (nowMs ?? DateTime.now().millisecondsSinceEpoch) + extra * 1000;
    return w.myEndsAt == null ? end : math.min(w.myEndsAt!, end);
  }

  final choice = await showUDialog<bool>(
    context: context,
    builder: (context) => UDialog(
      key: const ValueKey('exam-stop-dialog'),
      title: Text(l10n.examStopTitle),
      content: ExamWindowNames(
        message: personal ? l10n.examTeachStopExtended : l10n.examStopExtended,
        names: [
          for (final w in holders)
            if (endOf(w) case final end?) '${w.name} ${l10n.examWindowEndsAt(zone.shortDateTime(end))}' else w.name,
        ],
        note: holders.any((w) => endOf(w) != null) && zone.differs(nowMs ?? DateTime.now().millisecondsSinceEpoch)
            ? l10n.zoneNote(zone.city(l10n))
            : null,
      ),
      actions: [
        UButton.quiet(onPressed: () => Navigator.of(context).pop(), label: Text(l10n.cancel)),
        UButton.danger(
          key: const ValueKey('exam-stop-everyone'),
          onPressed: () => Navigator.of(context).pop(true),
          label: Text(l10n.examStopEveryone),
        ),
        UButton(
          key: const ValueKey('exam-stop-class'),
          onPressed: () => Navigator.of(context).pop(false),
          label: Text(personal ? l10n.examTeachStopKeepExtra : l10n.examStopClassPeriod),
        ),
      ],
    ),
  );
  if (choice == null || !context.mounted) return null;
  if (!choice) return false;
  final ok = await confirm(
    context,
    title: l10n.examStopEveryone,
    message: l10n.examStopEveryoneConfirm,
    confirmLabel: l10n.examStopEveryone,
    destructive: true,
  );
  return ok ? true : null;
}

/// T-EXAM-14 individual windows (`/courses/{cid}/activities/{aid}/windows`, teachers and TAs): who has extra time or a make-up,
/// where each stands now; add (one or many students), edit, remove.
class ExamWindowsPage extends ConsumerWidget {
  const ExamWindowsPage({super.key, required this.courseId, required this.activityId});
  final String courseId;
  final String activityId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final key = (courseId: courseId, activityId: activityId);
    return UPage(
      strip: const ActivityPageNav(),
      title: Text(l10n.examWindowsTitle),
      actions: [
        UIconButton(
          key: const ValueKey('exam-windows-refresh'),
          tooltip: l10n.reload,
          onPressed: () => ref.invalidate(examWindowsProvider(key)),
          icon: AppIcons.refreshCw,
        ),
      ],
      body: ExamWindowsPanel(courseId: courseId, activityId: activityId),
    );
  }
}

class ExamWindowsPanel extends ConsumerWidget {
  const ExamWindowsPanel({super.key, required this.courseId, required this.activityId});
  final String courseId;
  final String activityId;

  ExamKey get _key => (courseId: courseId, activityId: activityId);

  Future<void> _edit(BuildContext context, WidgetRef ref, Activity exam, ExamWindowsView view, {ExamWindow? window}) async {
    final saved = await showExamWindowDialog(context, courseId: courseId, exam: exam, view: view, window: window);
    if (saved && context.mounted) {
      UToaster.of(context).show(AppLocalizations.of(context).examWindowSaved);
      ref.invalidate(examWindowsProvider(_key));
    }
  }

  Future<void> _delete(BuildContext context, WidgetRef ref, ExamWindow w) async {
    final l10n = AppLocalizations.of(context);
    final ok = await confirm(
      context,
      title: l10n.examWindowDelete,
      message: l10n.examWindowDeleteConfirm(w.name),
      confirmLabel: l10n.examWindowDelete,
      destructive: true,
    );
    if (!ok || !context.mounted) return;
    final toast = UToaster.of(context);
    // Optimistic delete: the row leaves at once, the request runs behind it, a failure restores
    // the row (and explains itself when the error names students). No whole-list re-read.
    final notifier = ref.read(examWindowsProvider(_key).notifier);
    notifier.removeWindow(w);
    try {
      await ref.read(examRepositoryProvider).deleteWindow(activityId, w.userId);
      toast.show(l10n.examWindowDeleted);
    } on Object catch (e) {
      notifier.restoreWindow(w);
      if (context.mounted && !await explainExamWindowError(context, ref, activityId, e, courseId: courseId)) {
        if (context.mounted) toast.show(ErrorCodeMapper.describe(context, e));
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final zone = ref.watch(courseZoneProvider(courseId));
    final async = ref.watch(examWindowsProvider(_key));
    final examAsync = ref.watch(_examActivityProvider(activityId));
    final view = async.value;
    final exam = examAsync.value;
    if (view == null || exam == null) {
      final error = async.error ?? examAsync.error;
      return error != null
          ? ErrorView(
              error: error,
              describe: ErrorCodeMapper.describe,
              onRetry: () {
                ref.invalidate(examWindowsProvider(_key));
                ref.invalidate(_examActivityProvider(activityId));
              },
            )
          : const ULoading();
    }
    final compact = WindowSize.of(context).isCompact;
    final personal = exam.exam?.isPersonal ?? false;
    final rows = [...view.results]..sort((a, b) => (a.seatNo ?? 1 << 30).compareTo(b.seatNo ?? 1 << 30));
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: PageColumn.wide),
        child: ListView(
          key: const ValueKey('exam-windows-panel'),
          padding: const EdgeInsets.all(16).clearOfBottom(context),
          children: [
            Text(exam.title, style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(l10n.examWindowsHint, style: theme.textTheme.bodyMedium),
            if (zone.differs(DateTime.now().millisecondsSinceEpoch)) ...[
              const SizedBox(height: 4),
              Text(l10n.zoneNote(zone.city(l10n)), key: const ValueKey('course-zone-note'), style: theme.textTheme.bodyMedium),
            ],
            if (view.makeupOpen) ...[
              const SizedBox(height: 8),
              PaperTag(
                personal ? l10n.examTeachMakeupOpenHint : l10n.examWindowMakeupOpenHint,
                key: const ValueKey('exam-windows-makeup-open'),
                variant: PaperTagVariant.brick,
              ),
            ],
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                UButton(
                  key: const ValueKey('exam-windows-add'),
                  onPressed: () => _edit(context, ref, exam, view),
                  icon: AppIcons.plus,
                  label: Text(l10n.examWindowsAdd),
                ),
                if (view.pendingCount > 0)
                  UChip(
                    key: const ValueKey('exam-windows-pending'),
                    label: l10n.examConsolePending(view.pendingCount),
                    icon: AppIcons.hourglass,
                  ),
              ],
            ),
            const SizedBox(height: 12),
            if (rows.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Text(l10n.examWindowsEmpty, key: const ValueKey('exam-windows-empty'), textAlign: TextAlign.center),
              )
            else if (compact)
              for (final w in rows)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: UObjectCard(
                    key: ValueKey('exam-window-${w.userId}'),
                    onTap: () => _edit(context, ref, exam, view, window: w),
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(w.name, style: theme.textTheme.titleSmall),
                              Text(examWindowSummary(l10n, w, zone)),
                              Text(
                                '${examWindowReasonLabel(l10n, w.reason)} · ${examWindowNowLabel(l10n, w, zone, personal: personal)}',
                                key: ValueKey('exam-window-${w.userId}-state'),
                                style: theme.textTheme.bodyMedium,
                              ),
                            ],
                          ),
                        ),
                        _deleteButton(context, ref, w),
                      ],
                    ),
                  ),
                )
            else
              UTable(
                key: const ValueKey('exam-windows-table'),
                columns: [
                  UColumn(label: l10n.examSeat, numeric: true),
                  UColumn(label: l10n.examStudent),
                  UColumn(label: l10n.examWindowsTitle),
                  UColumn(label: l10n.examWindowReason),
                  UColumn(label: l10n.examMonitorColState),
                  const UColumn(label: ''),
                ],
                rows: [
                  for (final w in rows)
                    URowData(
                      key: ValueKey('exam-window-${w.userId}'),
                      onTap: () => _edit(context, ref, exam, view, window: w),
                      highlight: w.state == 'extended' || w.state == 'makeup',
                      cells: [
                        Text(w.seatNo?.toString() ?? '–'),
                        Text([w.displayName, ?w.studentNo].join(' ')),
                        Text(examWindowSummary(l10n, w, zone)),
                        Text(examWindowReasonLabel(l10n, w.reason)),
                        Text(examWindowNowLabel(l10n, w, zone, personal: personal), key: ValueKey('exam-window-${w.userId}-state')),
                        _deleteButton(context, ref, w),
                      ],
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _deleteButton(BuildContext context, WidgetRef ref, ExamWindow w) => UIconButton(
    key: ValueKey('exam-window-${w.userId}-delete'),
    tooltip: AppLocalizations.of(context).examWindowDelete,
    onPressed: () => _delete(context, ref, w),
    icon: AppIcons.trash2,
  );
}

/// Add (pick students) or edit (one student's) individual time. True once saved.
Future<bool> showExamWindowDialog(
  BuildContext context, {
  required String courseId,
  required Activity exam,
  required ExamWindowsView view,
  ExamWindow? window,
}) async =>
    await showUDialog<bool>(
      context: context,
      builder: (context) => ExamWindowDialog(courseId: courseId, exam: exam, view: view, window: window),
    ) ??
    false;

enum _Extra { none, minutes, multiplier }

class ExamWindowDialog extends ConsumerStatefulWidget {
  const ExamWindowDialog({super.key, required this.courseId, required this.exam, required this.view, this.window});
  final String courseId;
  final Activity exam;
  final ExamWindowsView view;

  /// Editing this student's window (no picker).
  final ExamWindow? window;

  @override
  ConsumerState<ExamWindowDialog> createState() => _ExamWindowDialogState();
}

class _ExamWindowDialogState extends ConsumerState<ExamWindowDialog> {
  final _picked = <String>{};
  final _names = <String, String>{};
  final _search = TextEditingController();
  late final _minutes = TextEditingController();
  late final _pct = TextEditingController();
  late final _length = TextEditingController();
  late final _note = TextEditingController(text: widget.window?.note ?? '');
  _Extra _extra = _Extra.minutes;
  bool _makeup = false;

  /// Epoch ms when this dialog opened, so the default make-up start stays the same while it is open.
  final int _openedAt = DateTime.now().millisecondsSinceEpoch;
  int? _startMs;
  String _reason = 'accommodation';
  bool _busy = false;
  bool _tried = false;
  Object? _error;

  bool get _personal => widget.exam.exam?.isPersonal ?? false;
  bool get _timed => widget.exam.durationSec != null;

  /// Chosen make-up start, else tomorrow 10:00.
  int _start(CourseZone zone) {
    if (_startMs case final ms?) return ms;
    final d = zone.wall(_openedAt);
    return zone.epoch(DateTime(d.year, d.month, d.day + 1, 10));
  }

  @override
  void initState() {
    super.initState();
    final w = widget.window;
    if (w == null) {
      _length.text = '${_defaultLength()}';
      return;
    }
    _picked.add(w.userId);
    _reason = w.reason;
    if (w.extraSec != null) {
      _extra = _Extra.minutes;
      _minutes.text = '${(w.extraSec! / 60).ceil()}';
    } else if (w.multiplierPct != null && _timed) {
      _extra = _Extra.multiplier;
      _pct.text = '${w.multiplierPct}';
    } else {
      _extra = _Extra.none;
    }
    if (w.hasMakeup) {
      _makeup = true;
      _startMs = w.makeupStartsAt!;
      _length.text = '${((w.makeupEndsAt! - w.makeupStartsAt!) / 60000).round()}';
    } else {
      _length.text = '${_defaultLength()}';
    }
  }

  @override
  void dispose() {
    for (final c in [_search, _minutes, _pct, _length, _note]) {
      c.dispose();
    }
    super.dispose();
  }

  /// The paper's own length with the extension (a multiplier or minutes), at most 3 h; an hour for an untimed exam.
  int _defaultLength() {
    final d = widget.exam.durationSec;
    if (d == null) return 60;
    var sec = d;
    final pct = int.tryParse(_pct.text);
    final min = int.tryParse(_minutes.text);
    if (_extra == _Extra.multiplier && pct != null) sec = d * pct ~/ 100;
    if (_extra == _Extra.minutes && min != null) sec = d + min * 60;
    return (sec / 60).ceil().clamp(1, 180);
  }

  String? get _minutesError {
    if (_extra != _Extra.minutes) return null;
    final v = int.tryParse(_minutes.text.trim());
    return v == null || v < 1 || v > 180 ? AppLocalizations.of(context).examWindowMinutesInvalid : null;
  }

  String? get _pctError {
    if (_extra != _Extra.multiplier) return null;
    final v = int.tryParse(_pct.text.trim());
    return v == null || v < 110 || v > 300 || v % 5 != 0 ? AppLocalizations.of(context).examWindowMultiplierInvalid : null;
  }

  String? get _lengthError {
    if (!_makeup) return null;
    final v = int.tryParse(_length.text.trim());
    return v == null || v < 1 || v > 180 ? AppLocalizations.of(context).examWindowMinutesInvalid : null;
  }

  String? get _formError {
    final l10n = AppLocalizations.of(context);
    if (_picked.isEmpty) return l10n.examWindowNoStudents;
    if (_extra == _Extra.none && !_makeup) return l10n.examWindowEmptyInput;
    return null;
  }

  ExamWindowInput _input(CourseZone zone) {
    final startMs = _start(zone);
    return ExamWindowInput(
      extraSec: _extra == _Extra.minutes ? int.parse(_minutes.text.trim()) * 60 : null,
      multiplierPct: _extra == _Extra.multiplier ? int.parse(_pct.text.trim()) : null,
      makeupStartsAt: _makeup ? startMs : null,
      makeupEndsAt: _makeup ? startMs + int.parse(_length.text.trim()) * 60000 : null,
      reason: _reason,
      note: _note.text,
    );
  }

  Future<void> _save() async {
    setState(() => _tried = true);
    if (_formError != null || _minutesError != null || _pctError != null || _lengthError != null) return;
    final zone = ref.read(courseZoneProvider(widget.courseId));
    setState(() {
      _busy = true;
      _error = null;
    });
    final repo = ref.read(examRepositoryProvider);
    final aid = widget.exam.id;
    try {
      final input = _input(zone);
      if (_picked.length == 1) {
        final uid = _picked.single;
        await repo.putWindow(aid, uid, input, rev: widget.window?.rev ?? widget.view.of(uid)?.rev);
      } else {
        await repo.bulkWindows(aid, _picked.toList(), input);
      }
      if (mounted) Navigator.of(context).pop(true);
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      if (!await explainExamWindowError(context, ref, aid, e, known: _names, courseId: widget.courseId)) {
        if (mounted) setState(() => _error = e);
      }
    }
  }

  Future<void> _pickDate() async {
    final zone = ref.read(courseZoneProvider(widget.courseId));
    final start = zone.wall(_start(zone));
    final today = zone.wall(DateTime.now().millisecondsSinceEpoch);
    final first = DateTime(today.year, today.month, today.day);
    final picked = await showUDatePicker(
      context: context,
      initialDate: start.isBefore(first) ? first : start,
      firstDate: first,
      lastDate: DateTime(first.year, first.month, first.day + 59),
    );
    if (picked == null || !mounted) return;
    setState(() => _startMs = zone.epoch(DateTime(picked.year, picked.month, picked.day, start.hour, start.minute)));
  }

  Future<void> _pickTime() async {
    final zone = ref.read(courseZoneProvider(widget.courseId));
    final start = zone.wall(_start(zone));
    final picked = await showUTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(start), minuteStep: 5);
    if (picked == null || !mounted) return;
    setState(() => _startMs = zone.epoch(DateTime(start.year, start.month, start.day, picked.hour, picked.minute)));
  }

  Widget _students(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final async = ref.watch(_courseStudentsProvider(widget.courseId));
    final all = async.value;
    if (all == null) {
      return async.hasError
          ? ErrorView(
              error: async.error!,
              describe: ErrorCodeMapper.describe,
              onRetry: () => ref.invalidate(_courseStudentsProvider(widget.courseId)),
            )
          : const SizedBox(height: 80, child: ULoading());
    }
    for (final m in all) {
      _names[m.userId] = _memberName(m);
    }
    final q = _search.text;
    final shown = [
      for (final m in all)
        if (m.matches(q)) m,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        UTextField(
          key: const ValueKey('window-search'),
          controller: _search,
          dense: true,
          prefixIcon: AppIcons.search,
          hint: l10n.examWindowSearch,
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 4),
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 220),
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final m in shown)
                UCheckRow(
                  key: ValueKey('window-student-${m.userId}'),
                  title: Text(_names[m.userId]!),
                  subtitle: widget.view.of(m.userId) == null ? null : Text(l10n.examWindowHasOne),
                  value: _picked.contains(m.userId),
                  onChanged: _busy || (!_picked.contains(m.userId) && _picked.length >= examWindowsBulkMax)
                      ? null
                      : (v) => setState(() => v ? _picked.add(m.userId) : _picked.remove(m.userId)),
                ),
            ],
          ),
        ),
        Text(l10n.examWindowSelected(_picked.length), key: const ValueKey('window-selected'), style: Theme.of(context).textTheme.bodySmall),
        if (_picked.length > 1 && _picked.any((u) => widget.view.of(u) != null))
          Text(
            l10n.examWindowBulkOverwrite,
            key: const ValueKey('window-bulk-overwrite'),
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: context.appColors.caution),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final zone = ref.watch(courseZoneProvider(widget.courseId));
    final startMs = _start(zone);
    final w = widget.window;
    final digits = [FilteringTextInputFormatter.digitsOnly];
    final formError = _tried ? _formError : null;
    return UDialog(
      key: const ValueKey('exam-window-dialog'),
      title: Text(w == null ? l10n.examWindowsAdd : l10n.examWindowEdit),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l10n.examWindowStudents, style: theme.textTheme.labelLarge),
            const SizedBox(height: 4),
            if (w != null) Text(w.name, key: const ValueKey('window-student-fixed')) else _students(context),
            const SizedBox(height: 16),
            Text(l10n.examWindowExtra, style: theme.textTheme.labelLarge),
            const SizedBox(height: 4),
            USegmented<_Extra>(
              key: const ValueKey('window-extra'),
              expand: true,
              segments: [
                USegment(value: _Extra.none, label: l10n.examWindowExtraNone, key: const ValueKey('window-extra-none')),
                USegment(value: _Extra.minutes, label: l10n.examWindowExtraMinutes, key: const ValueKey('window-extra-minutes')),
                // A multiplier needs the paper's own length.
                if (_timed)
                  USegment(value: _Extra.multiplier, label: l10n.examWindowExtraMultiplier, key: const ValueKey('window-extra-multiplier')),
              ],
              selected: _extra,
              onChanged: (v) => setState(() => _extra = v),
            ),
            if (_extra == _Extra.minutes) ...[
              const SizedBox(height: 8),
              UTextField(
                key: const ValueKey('window-minutes'),
                controller: _minutes,
                dense: true,
                keyboardType: TextInputType.number,
                inputFormatters: digits,
                label: l10n.examWindowMinutes,
                error: _tried ? _minutesError : null,
                onChanged: (_) => setState(() {}),
              ),
            ],
            if (_extra == _Extra.multiplier) ...[
              const SizedBox(height: 8),
              UTextField(
                key: const ValueKey('window-multiplier'),
                controller: _pct,
                dense: true,
                keyboardType: TextInputType.number,
                inputFormatters: digits,
                label: l10n.examWindowMultiplierLabel,
                error: _tried ? _pctError : null,
                onChanged: (_) => setState(() {}),
              ),
            ],
            if (_personal && _extra != _Extra.none && !widget.view.makeupOpen) ...[
              const SizedBox(height: 4),
              Text(l10n.examTeachExtraHint, key: const ValueKey('window-extra-hint'), style: theme.textTheme.bodyMedium),
            ],
            // SDD §22.32.12 #2: during a make-up reopen only make-up periods count.
            if (widget.view.makeupOpen && _extra != _Extra.none) ...[
              const SizedBox(height: 8),
              Text(
                _personal ? l10n.examTeachMakeupOpenHint : l10n.examWindowMakeupOpenHint,
                key: const ValueKey('window-makeup-open-hint'),
                style: theme.textTheme.bodyMedium?.copyWith(color: context.appColors.caution),
              ),
            ],
            const SizedBox(height: 12),
            USwitchRow(
              key: const ValueKey('window-makeup'),
              title: Text(l10n.examWindowMakeup),
              value: _makeup,
              onChanged: _busy
                  ? null
                  : (v) => setState(() {
                      _makeup = v;
                      if (v && w?.hasMakeup != true) _length.text = '${_defaultLength()}';
                    }),
            ),
            if (_makeup) ...[
              const SizedBox(height: 8),
              UFitRow(
                children: [
                  UButton.secondary(
                    key: const ValueKey('window-makeup-date'),
                    expand: true,
                    onPressed: _busy ? null : _pickDate,
                    icon: AppIcons.calendar,
                    label: Text(zone.date(startMs)),
                  ),
                  UButton.secondary(
                    key: const ValueKey('window-makeup-time'),
                    expand: true,
                    onPressed: _busy ? null : _pickTime,
                    icon: AppIcons.clock,
                    label: Text(zone.clock(startMs)),
                  ),
                ],
              ),
              if (zone.note(l10n, startMs) case final note?)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(note, key: const ValueKey('course-zone-note'), style: theme.textTheme.bodySmall),
                ),
              const SizedBox(height: 8),
              UTextField(
                key: const ValueKey('window-makeup-length'),
                controller: _length,
                dense: true,
                keyboardType: TextInputType.number,
                inputFormatters: digits,
                label: _personal ? l10n.examTeachMakeupLength : l10n.examWindowMakeupLength,
                error: _tried ? _lengthError : ErrorCodeMapper.fieldError(l10n, _error, 'makeup_ends_at'),
                onChanged: (_) => setState(() {}),
              ),
              if (_personal) ...[
                const SizedBox(height: 4),
                Text(
                  _timed ? l10n.examTeachMakeupHint : l10n.examTeachMakeupHintNoLimit,
                  key: const ValueKey('window-makeup-hint'),
                  style: theme.textTheme.bodyMedium,
                ),
              ],
            ],
            const SizedBox(height: 12),
            USelect<String>(
              key: const ValueKey('window-reason'),
              label: l10n.examWindowReason,
              dense: true,
              value: _reason,
              options: [for (final r in examWindowReasons) USelectOption(r, examWindowReasonLabel(l10n, r))],
              onChanged: _busy ? null : (r) => setState(() => _reason = r),
            ),
            const SizedBox(height: 8),
            UTextField(
              key: const ValueKey('window-note'),
              controller: _note,
              dense: true,
              maxLength: 200,
              maxLines: 2,
              label: l10n.examWindowNote,
            ),
            if (formError != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  formError,
                  key: const ValueKey('window-form-error'),
                  style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.error),
                ),
              ),
            ErrorBanner(error: _error),
          ],
        ),
      ),
      actions: [
        UButton.quiet(onPressed: _busy ? null : () => Navigator.of(context).pop(false), label: Text(l10n.cancel)),
        SubmitButton(key: const ValueKey('window-save'), label: l10n.save, busy: _busy, onPressed: _save),
      ],
    );
  }
}

/// Console line of an exam's windows (T-EXAM-14): on extra time now, in a make-up now, still to come, and the way in.
class ExamWindowsConsoleSummary extends ConsumerWidget {
  const ExamWindowsConsoleSummary({super.key, required this.courseId, required this.activityId});
  final String courseId;
  final String activityId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final view = ref.watch(examWindowsProvider((courseId: courseId, activityId: activityId))).value;
    final extended = view?.extendedNow ?? const <ExamWindow>[];
    final makeup = view?.makeupNow ?? const <ExamWindow>[];
    final pending = view?.pendingCount ?? 0;
    String names(List<ExamWindow> ws) => ws.map((w) => w.name).join(', ');
    // Phones have no hover: a tap opens the full list.
    void open(bool _) => context.push('/courses/$courseId/activities/$activityId/windows');
    return Wrap(
      key: const ValueKey('exam-windows-summary'),
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (extended.isNotEmpty)
          UTooltip(
            message: names(extended),
            child: UChip(
              key: const ValueKey('exam-console-extended'),
              onSelected: open,
              label: l10n.examConsoleExtended(extended.length),
              icon: AppIcons.timer,
            ),
          ),
        if (makeup.isNotEmpty)
          UTooltip(
            message: names(makeup),
            child: UChip(
              key: const ValueKey('exam-console-makeup'),
              onSelected: open,
              label: l10n.examConsoleMakeup(makeup.length),
              icon: AppIcons.calendarClock,
            ),
          ),
        if (pending > 0)
          UChip(
            key: const ValueKey('exam-console-pending'),
            onSelected: open,
            label: l10n.examConsolePending(pending),
            icon: AppIcons.hourglass,
          ),
      ],
    );
  }
}

/// Whether [e] is `exam.errWindowsPending`.
bool isWindowsPending(Object e) => ApiClient.errorOf(e).code == 'exam.errWindowsPending';
