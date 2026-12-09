import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/realtime/live_controller.dart';
import '../../core/realtime/live_state.dart';
import '../../core/routing/routes.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/paging/paged.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/countdown.dart';
import '../../shared/widgets/empty_view.dart';
import '../activities/activities_repository.dart';
import '../activities/activity_labels.dart';
import '../activities/activity_models.dart';

/// Local midnight: "today" as the student sees it.
int _startOfToday() {
  final n = DateTime.now();
  return DateTime(n.year, n.month, n.day).millisecondsSinceEpoch;
}

/// One exam in a list: what it is called, whether it runs (and how long it has left) and the way to its page.
class _ExamEntry {
  const _ExamEntry({required this.id, required this.title, required this.open, this.endsAt});
  final String id;
  final String title;
  final bool open;
  final int? endsAt;
}

/// The exams opened today, on the student's live tab: the open ones with their time left, the ended ones to look
/// at, and the way to every exam of the course. Several exams never share one screen: each opens its own page.
class TodayExams extends ConsumerStatefulWidget {
  const TodayExams({super.key, required this.courseId});
  final String courseId;

  @override
  ConsumerState<TodayExams> createState() => _TodayExamsState();
}

class _TodayExamsState extends ConsumerState<TodayExams> {
  List<Activity> _today = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final page = await ref.read(activitiesRepositoryProvider).list(widget.courseId, kind: 'exam', openedSince: _startOfToday());
      if (mounted) setState(() => _today = page.items);
    } on Object {
      // The open ones still come from the live channel; the list is read again on the next change.
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    ref.listen(liveProvider(widget.courseId).select((s) => s.settledRevision), (_, _) => _load());
    final live = ref.watch(liveProvider(widget.courseId));
    final entries = <String, _ExamEntry>{
      for (final a in _today) a.id: _ExamEntry(id: a.id, title: a.title, open: a.status == 'open', endsAt: a.myEndsAt ?? a.endsAt),
      // The live channel knows first (an exam opened a second ago) and has the running state.
      for (final LiveActivity a in live.activities.values)
        if (a.kind == 'exam' && a.isOpen) a.id: _ExamEntry(id: a.id, title: a.title, open: true, endsAt: a.myEndsAt ?? a.endsAt),
    };
    if (entries.isEmpty) return const SizedBox.shrink();
    final list = entries.values.toList()..sort((a, b) => (a.open == b.open) ? 0 : (a.open ? -1 : 1));
    return Padding(
      key: const ValueKey('today-exams'),
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text(l10n.examsToday, style: theme.textTheme.titleSmall)),
              UButton.quiet(
                key: const ValueKey('all-exams'),
                onPressed: () => context.go(Routes.exams(widget.courseId)),
                label: Text(l10n.examsAll),
              ),
            ],
          ),
          for (final e in list)
            Padding(
              padding: const EdgeInsets.only(right: 8, bottom: 8),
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
    return UCard(
      key: ValueKey('live-exam-${exam.id}'),
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
      child: Row(
        children: [
          Icon(AppIcons.fileQuestionMark, color: exam.open ? theme.colorScheme.primary : theme.colorScheme.onSurfaceVariant),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(exam.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleMedium),
                Row(
                  children: [
                    Text(exam.open ? l10n.liveExamInProgress : l10n.actStatusClosed, style: theme.textTheme.bodySmall),
                    if (exam.open && endsAt != null) ...[
                      Text(' · ', style: theme.textTheme.bodySmall),
                      Countdown(endsAt: endsAt, offsetMs: offsetMs, style: theme.textTheme.bodySmall),
                    ],
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          exam.open
              ? UButton(key: ValueKey('live-exam-open-${exam.id}'), onPressed: open, label: Text(l10n.liveExamOpen))
              : UButton.secondary(key: ValueKey('live-exam-open-${exam.id}'), onPressed: open, label: Text(l10n.examsView)),
        ],
      ),
    );
  }
}

/// Every exam of the course the student may see, newest first, on its own page (the live tab shows today's).
class ExamsPage extends ConsumerStatefulWidget {
  const ExamsPage({super.key, required this.courseId});
  final String courseId;

  @override
  ConsumerState<ExamsPage> createState() => _ExamsPageState();
}

class _ExamsPageState extends ConsumerState<ExamsPage> {
  late final PagedController<Activity> _list = PagedController(
    (cursor) => ref.read(activitiesRepositoryProvider).list(widget.courseId, kind: 'exam', cursor: cursor),
  );

  @override
  void initState() {
    super.initState();
    _list.loadMore();
  }

  @override
  void dispose() {
    _list.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    ref.listen(liveProvider(widget.courseId).select((s) => s.settledRevision), (_, _) => _list.reload());
    return UPage(
      key: const ValueKey('exams-page'),
      title: Text(l10n.examsTitle),
      leading: UBackButton(
        onPressed: () => context.canPop() ? context.pop() : context.go(Routes.courseTab(widget.courseId, 'live')),
      ),
      body: PagedListView<Activity>(
        controller: _list,
        padding: EdgeInsets.zero,
        empty: EmptyView(key: const ValueKey('exams-empty'), icon: AppIcons.fileQuestionMark, message: l10n.examsEmpty),
        itemBuilder: (context, a) => URow(
          key: ValueKey('exam-row-${a.id}'),
          leading: const Icon(AppIcons.fileQuestionMark),
          title: Text(a.title, maxLines: 2, overflow: TextOverflow.ellipsis),
          subtitle: Text(a.status == 'open' ? l10n.liveExamInProgress : actStatusLabel(l10n, a.status)),
          trailing: a.status == 'open' ? const Icon(AppIcons.zap) : null,
          onTap: () => context.go(Routes.exam(widget.courseId, a.id)),
        ),
      ),
    );
  }
}
