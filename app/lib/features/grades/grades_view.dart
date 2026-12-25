import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/realtime/changed_reader.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/realtime/live_state.dart' show ContentEvent;
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/empty_view.dart';
import '../ai_changes/ai_changes_repository.dart' show listenAiUndone;
import '../exam/exam_models.dart' as exam show formatScore;
import '../stats/stats_controller.dart';
import '../stats/stats_models.dart';
import '../stats/stats_table.dart';
import 'grade_models.dart';
import 'grade_scheme_dialog.dart';
import 'grades_repository.dart';

/// T-GRD-08 (staff): one row per student — each weighted component and the weighted total.
/// A component the course has no data for yet is struck out above the table and left out of the total.
/// Then one column per assignment (T-HW-03): the score for scored ones, handed in or not for the others.
class GradesView extends ConsumerStatefulWidget {
  const GradesView({super.key, required this.courseId});
  final String courseId;

  @override
  ConsumerState<GradesView> createState() => _GradesViewState();
}

class _GradesViewState extends ConsumerState<GradesView> with AutomaticKeepAliveClientMixin {
  List<GradeComponentInfo> _components = const [];
  List<GradeHwColumn> _assignments = const [];
  late final _c = StatsController<GradeRow>(
    (cursor) => ref
        .read(gradesRepositoryProvider)
        .page(
          widget.courseId,
          cursor: cursor,
          onComponents: cursor == null
              ? (c, a) {
                  _components = c;
                  _assignments = a;
                }
              : null,
        ),
    idOf: (r) => r.userId,
  );

  /// What changes a total reaches the staff table as a signal (docs/02-SDD.md 9.4.5): a hint (`grades`: the scheme; `exam_grading`,
  /// `exams`: exam scores; `attendance`) or an event the screens of the course already get (an exam grade, an assignment score,
  /// an assignment edit). However many arrive, the table is read again at most once per [changedReadGap], after the usual
  /// spread, without blanking the table (the old rows stay until the new ones are complete).
  late final ChangedReader _reader = ChangedReader(_refresh, active: () => mounted);
  StreamSubscription<ContentEvent>? _sub;

  Future<void> _refresh() async {
    ref.invalidate(gradeSchemeProvider(widget.courseId));
    await _c.refreshQuietly();
  }

  @override
  void initState() {
    super.initState();
    _c.reload();
    _sub = ref
        .read(liveProvider(widget.courseId).notifier)
        .events
        .map(ContentEvent.parse)
        .where((e) => e != null && _moves(e))
        .cast<ContentEvent>()
        .listen((_) => _reader.hint());
  }

  /// Events that can change someone's total: an exam grade, an assignment score (not a hand-in), any assignment change.
  static bool _moves(ContentEvent e) =>
      e.type == 'grade.changed' || e.type == 'assignment.changed' || (e.type == 'submission.changed' && e.op == 'grade');

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    _reader.dispose();
    _c.dispose();
    super.dispose();
  }

  Future<void> _editScheme() async {
    final toast = UToaster.of(context);
    try {
      final scheme = await ref.read(gradeSchemeProvider(widget.courseId).future);
      if (!mounted) return;
      final saved = await showGradeSchemeDialog(context, courseId: widget.courseId, scheme: scheme);
      if (saved == null || !mounted) return;
      ref.invalidate(gradeSchemeProvider(widget.courseId));
      await _c.reload();
    } on Object catch (e) {
      if (mounted) toast.show(ErrorCodeMapper.describe(context, e));
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    for (final scope in const ['grades', 'exam_grading', 'exams', 'attendance']) {
      listenChangedScope(ref, widget.courseId, scope, _reader);
    }
    listenReconnect(ref, widget.courseId, _reader);
    listenAiUndone(ref, widget.courseId, const {'grade', 'grade_scheme'}, _refresh);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Row(
            children: [
              Expanded(
                child: ListenableBuilder(
                  listenable: _c,
                  builder: (context, _) => Wrap(
                    spacing: 12,
                    runSpacing: 4,
                    children: [
                      for (final k in _components)
                        Text(
                          '${gradeComponentLabel(l10n, k.key)} ${k.weight}%',
                          key: ValueKey('grade-component-${k.key}'),
                          style: theme.textTheme.labelLarge?.copyWith(
                            decoration: k.available ? null : TextDecoration.lineThrough,
                            color: k.available ? null : theme.colorScheme.outline,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              // D52: export entry on the grades page itself (the exports page under stats).
              UButton.secondary(
                key: const ValueKey('grade-export'),
                onPressed: () => context.push('/courses/${widget.courseId}/stats/exports'),
                icon: AppIcons.download,
                label: Text(l10n.exportTitle),
              ),
              const SizedBox(width: 8),
              UButton.secondary(
                key: const ValueKey('grade-settings'),
                onPressed: _editScheme,
                icon: AppIcons.settings,
                label: Text(l10n.gradeSettings),
              ),
            ],
          ),
        ),
        Expanded(
          child: StatsStateView<GradeRow>(
            controller: _c,
            onRefresh: () {
              ref.invalidate(gradeSchemeProvider(widget.courseId));
              return _c.refresh();
            },
            isEmpty: (c) => c.items.isEmpty || !_components.any((k) => k.available),
            empty: EmptyView(
              key: const ValueKey('grades-empty'),
              icon: AppIcons.table,
              kind: EmptyKind.ended,
              message: l10n.gradeEmpty,
              hint: l10n.emptyStatsHint,
            ),
            data: (context, c) => ListView(
              key: const ValueKey('grades'),
              padding: const EdgeInsets.all(16),
              children: [
                SortableStatsTable<GradeRow>(
                  key: const ValueKey('grades-table'),
                  rowKey: (r) => ValueKey('grade-${r.userId}'),
                  rows: c.items,
                  columns: [
                    StatsColumn<GradeRow>(l10n.statsSeat, (r) => r.seatNo ?? 1 << 30, (r) => r.seatNo?.toString() ?? '—'),
                    StatsColumn<GradeRow>(l10n.statsStudent, (r) => r.label, (r) => r.label, numeric: false),
                    for (final k in _components.where((k) => k.available))
                      StatsColumn<GradeRow>(
                        gradeComponentLabel(l10n, k.key),
                        (r) => rateKey(r.scores[k.key]),
                        (r) => formatRate(r.scores[k.key]),
                      ),
                    StatsColumn<GradeRow>(l10n.gradeTab, (r) => r.total ?? -1, (r) => formatScore(r.total)),
                    for (final a in _assignments)
                      StatsColumn<GradeRow>(
                        _hwHeader(l10n, a),
                        (r) => _hwSortKey(r.homework[a.id]),
                        (r) => _hwCell(l10n, a, r.homework[a.id]),
                      ),
                  ],
                ),
                if (c.error != null) StatsPageError(error: c.error!, onRetry: c.retryNow),
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(l10n.statsClosedOnly, style: theme.textTheme.bodyMedium),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Not handed in sorts first, then handed in but not graded, then by score.
double _hwSortKey(GradeHwCell? c) => c == null || !c.submitted ? -2 : (c.score ?? -1);

String _hwCell(AppLocalizations l10n, GradeHwColumn a, GradeHwCell? c) {
  if (c == null || !c.submitted) return l10n.hwNotSubmitted;
  if (a.maxScore == null) return l10n.hwSubmitted;
  return c.score == null ? l10n.hwNotGraded : exam.formatScore(c.score);
}

/// Column title: the full marks, and "not released" while students cannot see the scores (as in the export).
String _hwHeader(AppLocalizations l10n, GradeHwColumn a) {
  if (a.maxScore == null) return a.title;
  final marks = l10n.hwFullMarksOf(exam.formatScore(a.maxScore));
  return l10n.gradeHwColumn(a.title, a.scoresReleased ? marks : l10n.gradeHwUnreleased(marks));
}
