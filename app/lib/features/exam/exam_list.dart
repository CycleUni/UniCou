import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/realtime/course_changed.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/realtime/live_state.dart';
import '../../core/routing/routes.dart';
import '../../core/theme/app_icons.dart';
import '../../core/time/clock.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/paging/paged.dart';
import '../../shared/paper/paper.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/countdown.dart';
import '../../shared/widgets/empty_view.dart';
import '../activities/activities_repository.dart';
import '../activities/activity_labels.dart';
import '../activities/activity_models.dart';
import '../activities/live_rows.dart';
import '../courses/courses_repository.dart' show courseProvider, startOfToday;

/// The course details whose brought-along exams were used: they are fresh only as the page opens.
final _usedExams = Expando<bool>();

/// One exam in a list: what it is called, whether it runs (and how long it has left) and the way to its page.
class _ExamEntry {
  const _ExamEntry({required this.id, required this.title, required this.open, this.endsAt, this.handedIn = false});
  final String id;
  final String title;
  final bool open;
  final int? endsAt;

  /// My paper is in.
  final bool handedIn;
}

/// Known from the live copy: the server says so, my accepted answers, or a hand-in of this visit.
bool examHandedIn(LiveActivity a) => a.handedIn || a.mine.isNotEmpty || a.submissionRev > 0;

/// The exams opened today, on the student's live tab: the open ones with their time left, the ended ones to look
/// at, and the way to every exam of the course. Several exams never share one screen: each opens its own page.
class TodayExams extends ConsumerStatefulWidget {
  const TodayExams({super.key, required this.courseId, this.openOnly = false});
  final String courseId;

  /// Something else is being answered below: the ended ones stay on the exams tab and leave it the room.
  final bool openOnly;

  @override
  ConsumerState<TodayExams> createState() => _TodayExamsState();
}

class _TodayExamsState extends ConsumerState<TodayExams> {
  List<Activity> _today = const [];

  /// Exams seen open on the live channel since the list was read, by id: still listed (as ended) once they settle.
  /// The channel says when one opens, ends and settles, so none of that re-reads the list: every student of a class
  /// sits on this tab when the teacher opens attendance or a question.
  final Map<String, String> _seen = {};

  @override
  void initState() {
    super.initState();
    _first();
    ref.listenManual(liveProvider(widget.courseId).select((s) => s.activities), _seeOpen, fireImmediately: true);
    // Back from a gap the channel could not replay: what ended meanwhile is only in D1.
    ref.listenManual(liveProvider(widget.courseId).select((s) => s.resyncRevision), (_, _) => spreadFetch(_load));
  }

  void _seeOpen(Map<String, LiveActivity>? prev, Map<String, LiveActivity> acts) {
    final open = {
      for (final a in acts.values)
        if (a.kind == 'exam' && a.isOpen) a.id: a.title,
    };
    if (open.keys.every(_seen.containsKey)) return;
    // The first call comes from initState, before the first build.
    if (prev == null) {
      _seen.addAll(open);
    } else if (mounted) {
      setState(() => _seen.addAll(open));
    }
  }

  /// The course page opening brings today's exams along with the course: used once, instead of a request of their own.
  Future<void> _first() async {
    final opened = await _openedExams();
    if (opened == null) return _load();
    if (mounted) setState(() => _today = opened);
  }

  Future<List<Activity>?> _openedExams() async {
    try {
      // Only a course already being read: this never starts a read of the course just for its exams.
      // ignore: deprecated_member_use
      if (!ref.exists(courseProvider(widget.courseId))) return null;
      final detail = await ref.read(courseProvider(widget.courseId).future);
      final exams = detail.examsToday;
      if (exams == null || _usedExams[detail] == true || !mounted) return null;
      if (ref.read(clockProvider)().millisecondsSinceEpoch - detail.receivedAt > 60000) return null;
      _usedExams[detail] = true;
      return [for (final e in exams) Activity.fromJson(e)];
    } on Object {
      return null;
    }
  }

  Future<void> _load() async {
    if (!mounted) return; // a spread re-read can come due after the tab closed
    try {
      final page = await ref.read(activitiesRepositoryProvider).list(widget.courseId, kind: 'exam', openedSince: startOfToday());
      if (mounted) setState(() => _today = page.items);
    } on Object {
      // The open ones still come from the live channel; the list is read again after the next gap.
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final live = ref.watch(liveProvider(widget.courseId));
    final open = {
      for (final LiveActivity a in live.activities.values)
        if (a.kind == 'exam' && a.isOpen) a.id: a,
    };
    // Once the channel has its state it says which run; before that, D1's status stands.
    bool isOpen(Activity a) => live.synced ? open.containsKey(a.id) : a.status == 'open';
    final entries = <String, _ExamEntry>{
      for (final e in _seen.entries) e.key: _ExamEntry(id: e.key, title: e.value, open: false),
      for (final a in _today) a.id: _ExamEntry(id: a.id, title: a.title, open: isOpen(a), endsAt: a.myEndsAt ?? a.endsAt),
      // The live channel knows first (an exam opened a second ago) and has the running state.
      for (final a in open.values)
        a.id: _ExamEntry(id: a.id, title: a.title, open: true, endsAt: a.studentEndsAt, handedIn: examHandedIn(a)),
    };
    if (widget.openOnly) entries.removeWhere((_, e) => !e.open);
    // The class's question has the page to itself. This stays below it unseen, so that nothing is read again afterwards.
    if (ClassFocus.maybeOf(context) != null) return const SizedBox.shrink();
    if (entries.isEmpty) return const SizedBox.shrink();
    final list = entries.values.toList()..sort((a, b) => (a.open == b.open) ? 0 : (a.open ? -1 : 1));
    return Padding(
      key: const ValueKey('today-exams'),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // The whole list is the exams tab beside live; this is only today's.
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(l10n.examsToday, style: theme.textTheme.titleSmall),
          ),
          for (final e in list)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _ExamCard(courseId: widget.courseId, exam: e, offsetMs: live.offsetMs),
            ),
        ],
      ),
    );
  }
}

class _ExamCard extends StatelessWidget {
  const _ExamCard({required this.courseId, required this.exam, required this.offsetMs});
  final String courseId;
  final _ExamEntry exam;
  final int offsetMs;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final endsAt = exam.endsAt;
    void open() => context.go(Routes.exam(courseId, exam.id));
    return UObjectCard(
      key: ValueKey('live-exam-${exam.id}'),
      // Same inset as UObjectRow (16 / 16 / 12 / 16) so today's card lines up with the exam list rows.
      padding: const EdgeInsets.fromLTRB(16, 16, 12, 16),
      child: Row(
        children: [
          Icon(AppIcons.fileCheck, size: AppIconSize.lg, color: exam.open ? theme.colorScheme.primary : theme.colorScheme.onSurfaceVariant),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(exam.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleMedium),
                Row(
                  children: [
                    Text(
                      exam.handedIn
                          ? l10n.examStatusSubmitted
                          : exam.open
                          ? l10n.liveExamInProgress
                          : l10n.actStatusClosed,
                      style: theme.textTheme.bodyMedium,
                    ),
                    if (exam.open && endsAt != null) ...[
                      Text(' · ', style: theme.textTheme.bodyMedium),
                      Countdown(endsAt: endsAt, offsetMs: offsetMs, style: theme.textTheme.bodyMedium),
                    ],
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          exam.open && !exam.handedIn
              ? UButton(key: ValueKey('live-exam-open-${exam.id}'), onPressed: open, label: Text(l10n.liveExamOpen))
              : UButton.secondary(key: ValueKey('live-exam-open-${exam.id}'), onPressed: open, label: Text(l10n.examsView)),
        ],
      ),
    );
  }
}

/// The student's exams tab: every exam of the course they may see, newest first (the live tab shows today's).
/// Only an exam itself opens full screen.
class ExamsTab extends ConsumerStatefulWidget {
  const ExamsTab({super.key, required this.courseId});
  final String courseId;

  @override
  ConsumerState<ExamsTab> createState() => _ExamsTabState();
}

class _ExamsTabState extends ConsumerState<ExamsTab> {
  late final PagedController<Activity> _list = PagedController(
    (cursor) => ref.read(activitiesRepositoryProvider).list(widget.courseId, kind: 'exam', cursor: cursor),
  );

  @override
  void initState() {
    super.initState();
    _list.loadMore();
  }

  void _reload() => spreadFetch(_reloadNow);

  void _reloadNow() {
    if (mounted) _list.reload();
  }

  @override
  void dispose() {
    _list.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    // Every student of the class hears an activity open or settle at once: the push patches the row.
    listenLiveRows(ref, widget.courseId, _list, keeps: (k) => k == 'exam', reload: _reload);
    // Another teacher created, edited, scheduled or deleted an exam, or the server changed what a student's row shows
    // (docs/02-SDD.md 9.4.5): read the list once (spread 0..2 s). A student's own window (extra time, make-up) arrives as
    // `exam.window` and changes their row the same way.
    listenCourseChanged(ref, widget.courseId, 'exams', _list.reload, active: () => mounted);
    ref.listen(liveProvider(widget.courseId).select((s) => s.examWindows.values.fold<int>(0, (n, w) => n + w.serial)), (prev, next) {
      if (prev != null && next != prev) _reload();
    });
    return KeyedSubtree(
      key: const ValueKey('exams-tab'),
      child: PagedListView<Activity>(
        controller: _list,
        ruled: true,
        // Ruled rows inside the 16 px page margin.
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 88),
        // D22: this is the student exam list; no create button, only the next step.
        empty: EmptyView(
          key: const ValueKey('exams-empty'),
          icon: AppIcons.fileCheck,
          message: l10n.examsEmpty,
          hint: l10n.emptyStudentExamHint,
        ),
        itemBuilder: (context, a) => UListRow(
          key: ValueKey('exam-row-${a.id}'),
          // A running exam stands out (it is also on live); the list keeps the newest-first order.
          leading: Icon(AppIcons.fileCheck, color: a.status == 'open' ? Theme.of(context).colorScheme.primary : null),
          title: Text(a.title, maxLines: 2, overflow: TextOverflow.ellipsis),
          subtitle: Text(
            a.status == 'open' ? l10n.liveExamInProgress : actStatusLabel(l10n, a.status),
            style: a.status == 'open' ? TextStyle(color: Theme.of(context).colorScheme.primary) : null,
          ),
          trailing: const Icon(AppIcons.chevronRight),
          onTap: () => context.go(Routes.exam(widget.courseId, a.id, from: 'exams')),
        ),
      ),
    );
  }
}
