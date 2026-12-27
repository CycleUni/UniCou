import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/realtime/changed_reader.dart';
import '../../core/realtime/course_changed.dart' show leastBetweenReads;
import '../../core/realtime/live_controller.dart' show liveProvider;
import '../../core/routing/routes.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/paper/paper.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/action_bar.dart';
import '../../shared/widgets/empty_view.dart';
import '../ai_changes/ai_changes_repository.dart' show listenAiUndone;
import '../courses/course_models.dart';
import '../courses/courses_repository.dart';
import '../grades/grades_view.dart';
import '../study/hotspots_dialog.dart';
import 'my_stats_view.dart';
import 'stats_controller.dart';
import 'stats_models.dart';
import 'stats_repository.dart';
import 'stats_table.dart';

/// The least time between two live re-reads of a statistics view (POLICY, docs/02-SDD.md 9.4.6): the figures are cached by the server's
/// `stats_rev` and cost a scan of the course, so a busy class (sheets closing, overrides) is read at most this often.
const statsMinInterval = Duration(seconds: 30);

/// Course "stats" tab: for students their own statistics (S-GRD-01); for staff (T-GRD-01～04): grade summary, per-student and per-chapter answering, links
/// to the attendance summary (T-GRD-03, shared with the attendance tab) and to exports (T-GRD-05/06), and the weighted
/// course grade (T-GRD-08).
class StatsTab extends ConsumerStatefulWidget {
  const StatsTab({super.key, required this.courseId, this.heading = true});
  final String courseId;

  /// A student's "my statistics" title; off when the page around the tab already has it.
  final bool heading;

  @override
  ConsumerState<StatsTab> createState() => _StatsTabState();
}

class _StatsTabState extends ConsumerState<StatsTab> {
  int _tab = 0;

  /// Views opened so far: each one loads on first open and keeps its state after.
  final Set<int> _opened = {0};

  GoRouterDelegate? _router;
  bool _onTop = true;

  bool _computeOnTop() {
    final config = _router?.currentConfiguration;
    if (config == null || config.isEmpty || config.isError) return true;
    final loc = config.last.matchedLocation;
    return loc == Routes.courseTab(widget.courseId, 'stats') || loc == '/courses/${widget.courseId}/hub/stats';
  }

  void _onRoute() {
    if (!mounted) return;
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _onRoute());
      return;
    }
    final next = _computeOnTop();
    if (next != _onTop) setState(() => _onTop = next);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_router == null) {
      _router = GoRouter.maybeOf(context)?.routerDelegate;
      _router?.addListener(_onRoute);
      _onTop = _computeOnTop();
    }
  }

  @override
  void dispose() {
    _router?.removeListener(_onRoute);
    super.dispose();
  }

  void _select(int i) => setState(() {
    _tab = i;
    _opened.add(i);
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final courseId = widget.courseId;
    final visible = TickerMode.valuesOf(context).enabled && _onTop;
    final role = ref.watch(courseProvider(courseId)).value?.role;
    final views = <Widget Function()>[
      () => _SummaryView(courseId: courseId),
      () => _StudentsView(courseId: courseId),
      () => _FoldersView(courseId: courseId),
      () => GradesView(courseId: courseId),
    ];
    // Tab pages sit in the shell's nested navigator: give tables and rows a paper ground of their own.
    return ColoredBox(
      color: context.appColors.paper,
      child: switch (role) {
        null => const ULoading(),
        // S-GRD-01: students read their own numbers here.
        final r when !r.isStaff => MyStatsView(courseId: courseId, heading: widget.heading),
        _ => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Other pages (attendance table, alerts, export) apart from the data views below: an action bar
            // with a rule under it, so they do not read as a fourth tab of the segmented control.
            ActionBar(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              // D21: one primary action among the nine controls; the data views stay on the segmented control.
              primary: UButton(
                key: const ValueKey('stats-exports'),
                expand: true,
                onPressed: () => context.push('/courses/$courseId/stats/exports'),
                icon: AppIcons.download,
                label: Text(l10n.exportTitle),
              ),
              secondary: [
                UButton.secondary(
                  key: const ValueKey('stats-attendance'),
                  onPressed: () => context.push('/courses/$courseId/stats/attendance'),
                  icon: AppIcons.userCheck,
                  label: Text(l10n.attSummary),
                ),
                UButton.secondary(
                  key: const ValueKey('stats-alerts'),
                  onPressed: () => context.push('/courses/$courseId/stats/alerts'),
                  icon: AppIcons.bell,
                  label: Text(l10n.alertsTitle),
                ),
                UButton.secondary(
                  key: const ValueKey('stats-class-report'),
                  onPressed: () => context.push('/courses/$courseId/stats/class-report'),
                  icon: AppIcons.trendingUp,
                  label: Text(l10n.reportTitle),
                ),
                UButton.secondary(
                  key: const ValueKey('stats-hotspots'),
                  onPressed: () => showHotspots(context, ref, courseId),
                  icon: AppIcons.chartColumn,
                  label: Text(l10n.studyHotspots),
                ),
              ],
            ),
            const RuleDivider(),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: USegmented<int>(
                    segments: [
                      USegment(key: const ValueKey('stats-tab-summary'), value: 0, label: l10n.statsTabSummary),
                      USegment(key: const ValueKey('stats-tab-students'), value: 1, label: l10n.statsTabStudents),
                      USegment(key: const ValueKey('stats-tab-folders'), value: 2, label: l10n.statsTabFolders),
                      USegment(key: const ValueKey('stats-tab-grades'), value: 3, label: l10n.gradeTab),
                    ],
                    selected: _tab,
                    onChanged: _select,
                  ),
                ),
              ),
            ),
            Expanded(
              child: IndexedStack(
                index: _tab,
                sizing: StackFit.expand,
                children: [
                  for (var i = 0; i < views.length; i++)
                    _opened.contains(i) ? TickerMode(enabled: visible && i == _tab, child: views[i]()) : const SizedBox.shrink(),
                ],
              ),
            ),
          ],
        ),
      },
    );
  }
}

/// D36: an empty statistics view points to where the first data comes from: run a question, or take attendance.
Widget _statsEmptyAction(BuildContext context, AppLocalizations l10n, String courseId) => Wrap(
  spacing: 8,
  runSpacing: 8,
  alignment: WrapAlignment.center,
  children: [
    UButton(
      key: const ValueKey('stats-empty-activities'),
      onPressed: () => context.go('/courses/$courseId/activities'),
      icon: AppIcons.fileQuestionMark,
      label: Text(l10n.statsEmptyGoActivities),
    ),
    UButton.secondary(
      key: const ValueKey('stats-empty-attendance'),
      onPressed: () => context.go('/courses/$courseId/attendance'),
      icon: AppIcons.userCheck,
      label: Text(l10n.liveGoAttendance),
    ),
  ],
);

/// Footnote shared by the tables: only closed units count (SDD §10.6).
class _ClosedOnlyNote extends StatelessWidget {
  const _ClosedOnlyNote();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Text(AppLocalizations.of(context).statsClosedOnly, style: Theme.of(context).textTheme.bodyMedium),
  );
}

List<StatsColumn<S>> _studentColumns<S extends StudentStat>(AppLocalizations l10n) => [
  StatsColumn<S>(l10n.statsSeat, (r) => r.seatNo ?? 1 << 30, (r) => r.seatNo?.toString() ?? '—'),
  StatsColumn<S>(l10n.statsStudent, (r) => r.label, (r) => r.label, numeric: false),
];

List<StatsColumn<S>> _answerColumns<S extends StudentStat>(AppLocalizations l10n) => [
  StatsColumn<S>(l10n.statsItems, (r) => r.totalItems, (r) => '${r.totalItems}'),
  StatsColumn<S>(l10n.statsAnswered, (r) => r.answered, (r) => '${r.answered}'),
  StatsColumn<S>(l10n.statsAnswerRate, (r) => rateKey(r.answerRate), (r) => formatRate(r.answerRate)),
  StatsColumn<S>(l10n.statsCorrect, (r) => r.correct, (r) => '${r.correct}'),
  StatsColumn<S>(l10n.statsCorrectRate, (r) => rateKey(r.correctRate), (r) => formatRate(r.correctRate)),
];

/// Follows stats-affecting signals (settled sheets / activities, `course.changed stats`, reconnect, AI undo):
/// while this tab or sub-tab is covered, it only marks the controller stale and waits to be seen; when visible,
/// it reads quietly at most once per [statsMinInterval].
mixin _StatsViewRefresh<T, W extends ConsumerStatefulWidget> on ConsumerState<W> {
  String get courseId;
  StatsController<T> get controller;

  bool _visible = false;
  ChangedReader? _liveReader;
  ChangedReader get _reader => _liveReader ??= ChangedReader(
    () {
      if (mounted && _visible) unawaited(controller.refreshIfStale());
    },
    gap: leastBetweenReads(statsMinInterval),
    active: () => mounted && _visible,
  );

  void _onSignal() {
    controller.markStale();
    if (_visible) _reader.hint();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final now = TickerMode.valuesOf(context).enabled;
    final becameVisible = now && !_visible;
    _visible = now;
    if (becameVisible && controller.isStale) {
      scheduleMicrotask(() {
        if (mounted && _visible) unawaited(controller.refreshIfStale());
      });
    }
  }

  void listenStatsRefresh() {
    ref.listen<int?>(liveProvider(courseId).select((s) => s.changedRevision['stats']), (prev, next) {
      if (next != null && next != prev) _onSignal();
    });
    // Live attendance sheets and activities / exams settle through the course DO (not `course.changed stats`).
    ref.listen<int>(liveProvider(courseId).select((s) => s.closedRevision), (prev, next) {
      if (prev != null && next != prev) _onSignal();
    });
    ref.listen<int>(liveProvider(courseId).select((s) => s.reconnectRevision), (prev, next) {
      if (prev != null && next != prev) _onSignal();
    });
    listenAiUndone(ref, courseId, const {'grade', 'grade_scheme'}, _onSignal);
  }

  @override
  void dispose() {
    _liveReader?.dispose();
    super.dispose();
  }
}

/// T-GRD-04: one row per student — attendance and answering.
class _SummaryView extends ConsumerStatefulWidget {
  const _SummaryView({required this.courseId});
  final String courseId;

  @override
  ConsumerState<_SummaryView> createState() => _SummaryViewState();
}

class _SummaryViewState extends ConsumerState<_SummaryView>
    with AutomaticKeepAliveClientMixin, _StatsViewRefresh<SummaryStat, _SummaryView> {
  late final _c = StatsController<SummaryStat>(
    (cursor) => ref.read(statsRepositoryProvider).summary(widget.courseId, cursor: cursor),
    idOf: (r) => r.userId,
  );

  @override
  String get courseId => widget.courseId;

  @override
  StatsController<SummaryStat> get controller => _c;

  @override
  void initState() {
    super.initState();
    _c.reload();
  }

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    listenStatsRefresh();
    final l10n = AppLocalizations.of(context);
    return StatsStateView<SummaryStat>(
      controller: _c,
      // Nothing to show until a sheet or an activity has closed (or nobody is enrolled).
      isEmpty: (c) => c.items.isEmpty || ((c.total ?? 0) == 0 && c.items.every((r) => r.totalItems == 0)),
      empty: EmptyView(
        key: const ValueKey('stats-summary-empty'),
        icon: AppIcons.table,
        kind: EmptyKind.ended,
        message: l10n.statsEmpty,
        hint: l10n.emptyStatsHint,
        action: _statsEmptyAction(context, l10n, widget.courseId),
      ),
      data: (context, c) => ListView(
        key: const ValueKey('stats-summary'),
        padding: const EdgeInsets.all(16),
        children: [
          Text(l10n.attClosedSessions(c.total ?? 0)),
          SortableStatsTable<SummaryStat>(
            key: const ValueKey('stats-summary-table'),
            rowKey: (r) => ValueKey('summary-${r.userId}'),
            rows: c.items,
            columns: [
              ..._studentColumns<SummaryStat>(l10n),
              StatsColumn(l10n.attOnTime, (r) => r.onTime, (r) => '${r.onTime}'),
              StatsColumn(l10n.attLate, (r) => r.late, (r) => '${r.late}'),
              StatsColumn(l10n.attAbsent, (r) => r.absent, (r) => '${r.absent}'),
              StatsColumn(l10n.attLeave, (r) => r.leave, (r) => '${r.leave}'),
              StatsColumn(l10n.statsAttendanceRate, (r) => rateKey(r.attendanceRate), (r) => formatRate(r.attendanceRate)),
              ..._answerColumns<SummaryStat>(l10n),
            ],
          ),
          if (c.error != null) StatsPageError(error: c.error!, onRetry: c.retryNow),
          const _ClosedOnlyNote(),
        ],
      ),
    );
  }
}

/// T-GRD-01: per student, optionally one chapter.
class _StudentsView extends ConsumerStatefulWidget {
  const _StudentsView({required this.courseId});
  final String courseId;

  @override
  ConsumerState<_StudentsView> createState() => _StudentsViewState();
}

class _StudentsViewState extends ConsumerState<_StudentsView>
    with AutomaticKeepAliveClientMixin, _StatsViewRefresh<StudentStat, _StudentsView> {
  String? _folder;
  late final _c = StatsController<StudentStat>(_fetcher(null), idOf: (r) => r.userId);

  @override
  String get courseId => widget.courseId;

  @override
  StatsController<StudentStat> get controller => _c;

  @override
  void initState() {
    super.initState();
    _c.reload();
  }

  StatsFetcher<StudentStat> _fetcher(String? folder) =>
      (cursor) => ref.read(statsRepositoryProvider).students(widget.courseId, folder: folder, cursor: cursor);

  void _pick(String? folder) {
    if (folder == _folder) return;
    setState(() => _folder = folder);
    _c.setFetcher(_fetcher(folder));
  }

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    listenStatsRefresh();
    final l10n = AppLocalizations.of(context);
    final folders = ref.watch(foldersProvider(widget.courseId)).value ?? const <Folder>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: USelect<String?>(
                key: const ValueKey('stats-folder'),
                value: folders.any((f) => f.id == _folder) ? _folder : null,
                onChanged: _pick,
                options: [
                  USelectOption<String?>(null, l10n.statsAllFolders),
                  for (final f in folders) USelectOption<String?>(f.id, f.name),
                ],
              ),
            ),
          ),
        ),
        Expanded(
          child: StatsStateView<StudentStat>(
            controller: _c,
            isEmpty: (c) => c.items.isEmpty || c.items.every((r) => r.totalItems == 0),
            empty: EmptyView(
              key: const ValueKey('stats-students-empty'),
              icon: AppIcons.fileQuestionMark,
              kind: EmptyKind.ended,
              message: _folder == null ? l10n.statsEmpty : l10n.statsFolderEmpty,
              hint: l10n.emptyStatsHint,
              action: _statsEmptyAction(context, l10n, widget.courseId),
            ),
            data: (context, c) => ListView(
              key: const ValueKey('stats-students'),
              padding: const EdgeInsets.all(16),
              children: [
                SortableStatsTable<StudentStat>(
                  key: const ValueKey('stats-students-table'),
                  rowKey: (r) => ValueKey('student-${r.userId}'),
                  rows: c.items,
                  columns: [..._studentColumns<StudentStat>(l10n), ..._answerColumns<StudentStat>(l10n)],
                ),
                if (c.error != null) StatsPageError(error: c.error!, onRetry: c.retryNow),
                const _ClosedOnlyNote(),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// T-GRD-02: per chapter, anonymous activities included as aggregates.
class _FoldersView extends ConsumerStatefulWidget {
  const _FoldersView({required this.courseId});
  final String courseId;

  @override
  ConsumerState<_FoldersView> createState() => _FoldersViewState();
}

class _FoldersViewState extends ConsumerState<_FoldersView>
    with AutomaticKeepAliveClientMixin, _StatsViewRefresh<FolderStat, _FoldersView> {
  late final _c = StatsController<FolderStat>(
    (_) => ref.read(statsRepositoryProvider).folders(widget.courseId),
    idOf: (r) => r.folderId ?? '',
  );

  @override
  String get courseId => widget.courseId;

  @override
  StatsController<FolderStat> get controller => _c;

  @override
  void initState() {
    super.initState();
    _c.reload();
  }

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    listenStatsRefresh();
    final l10n = AppLocalizations.of(context);
    String name(FolderStat r) => r.folderName ?? l10n.statsUnfiled;
    return StatsStateView<FolderStat>(
      controller: _c,
      isEmpty: (c) => c.items.isEmpty,
      empty: EmptyView(
        key: const ValueKey('stats-folders-empty'),
        icon: AppIcons.folder,
        kind: EmptyKind.ended,
        message: l10n.statsEmpty,
        hint: l10n.emptyStatsHint,
        action: _statsEmptyAction(context, l10n, widget.courseId),
      ),
      data: (context, c) => ListView(
        key: const ValueKey('stats-folders'),
        padding: const EdgeInsets.all(16),
        children: [
          if (c.total != null) Text(l10n.statsRoster(c.total!)),
          SortableStatsTable<FolderStat>(
            key: const ValueKey('stats-folders-table'),
            rowKey: (r) => ValueKey('folder-${r.folderId ?? 'none'}'),
            rows: c.items,
            columns: [
              StatsColumn(l10n.statsFolder, name, name, numeric: false),
              StatsColumn(l10n.statsActivities, (r) => r.activities, (r) => '${r.activities}'),
              StatsColumn(l10n.statsItems, (r) => r.items, (r) => '${r.items}'),
              StatsColumn(l10n.statsAnswered, (r) => r.responses, (r) => '${r.responses}'),
              StatsColumn(l10n.statsAnswerRate, (r) => rateKey(r.answerRate), (r) => formatRate(r.answerRate)),
              StatsColumn(l10n.statsCorrectRate, (r) => rateKey(r.correctRate), (r) => formatRate(r.correctRate)),
            ],
          ),
          const _ClosedOnlyNote(),
        ],
      ),
    );
  }
}
