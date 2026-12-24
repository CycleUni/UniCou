import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/realtime/away_from_list.dart';
import '../../core/realtime/changed_reader.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/realtime/live_state.dart' show ContentEvent;
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/math/math_text.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/error_view.dart';
import '../activities/activities_repository.dart';
import '../activities/activity_labels.dart';
import '../activities/activity_models.dart';
import '../activities/activity_page_nav.dart';
import 'exam_actions.dart';
import 'exam_models.dart';
import 'exam_repository.dart';

/// T-EXAM-06 exam statistics (`/courses/{cid}/activities/{aid}/exam-stats`): class average, median, spread, the
/// score distribution, every item's answer status (correct rate / grading progress, average score) and
/// each student's score. Settled data only (409 while the exam is open or settling). A student row opens
/// their paper in grading; the score export is one tap away.
class ExamStatsPage extends ConsumerStatefulWidget {
  const ExamStatsPage({super.key, required this.courseId, required this.activityId});
  final String courseId;
  final String activityId;

  @override
  ConsumerState<ExamStatsPage> createState() => _ExamStatsPageState();
}

class _ExamStatsPageState extends ConsumerState<ExamStatsPage> {
  ExamStats? _stats;
  Activity? _activity;
  Object? _error;

  /// Grades, a bulk grade, a key change and corrections move the numbers: read again on the hint, at most once per gap (the page
  /// keeps showing the old numbers meanwhile).
  late final ChangedReader _reader = ChangedReader(_reread, active: () => mounted);

  /// Grades move the numbers only; the title and settings are read again when the exam itself changed or a gap may hide that.
  bool _activityDue = false;

  void _reread() => _load(activity: _activityDue || _activity == null);
  StreamSubscription<ContentEvent>? _sub;

  @override
  void initState() {
    super.initState();
    _load();
    _sub = ref
        .read(liveProvider(widget.courseId).notifier)
        .events
        .map(ContentEvent.parse)
        .where((e) => e != null && e.type == 'grade.changed' && e.id == widget.activityId)
        .cast<ContentEvent>()
        .listen((_) => _reader.hint());
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    _reader.dispose();
    super.dispose();
  }

  Future<void> _load({bool activity = true}) async {
    setState(() => _error = null);
    if (activity) _activityDue = false;
    try {
      final results = await Future.wait<Object>([
        ref.read(examRepositoryProvider).stats(widget.activityId),
        if (activity) ref.read(activitiesRepositoryProvider).get(widget.activityId),
      ]);
      if (!mounted) return;
      setState(() {
        _stats = results[0] as ExamStats;
        if (activity) _activity = results[1] as Activity;
      });
    } on Object catch (e) {
      if (activity) _activityDue = true;
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final s = _stats;
    final title = _activity?.title;
    ref.listen(
      liveProvider(widget.courseId).select((s) => (s.changedRevision['exams'], s.reconnectRevision)),
      (_, _) => _activityDue = true,
    );
    listenChangedScope(ref, widget.courseId, 'exam_grading', _reader, onlyId: widget.activityId);
    listenChangedScope(ref, widget.courseId, 'exams', _reader, onlyId: widget.activityId);
    listenReconnect(ref, widget.courseId, _reader);
    return UPage(
      strip: const ActivityPageNav(),
      title: Text(title == null ? l10n.examStatsTitle : '${l10n.examStatsTitle} · $title'),
      actions: [
        UIconButton(key: const ValueKey('exam-stats-refresh'), tooltip: l10n.reload, onPressed: _load, icon: AppIcons.refreshCw),
        if (_activity?.exam?.monitor ?? false)
          UIconButton(
            key: const ValueKey('exam-stats-monitor'),
            tooltip: l10n.examMonitorTitle,
            onPressed: () => context.push('/courses/${widget.courseId}/activities/${widget.activityId}/monitor'),
            icon: AppIcons.eye,
          ),
        UIconButton(
          key: const ValueKey('exam-stats-export'),
          tooltip: l10n.examExportScores,
          onPressed: () => showExamScoresExport(context, ref, courseId: widget.courseId, activityId: widget.activityId),
          icon: AppIcons.download,
        ),
      ],
      body: _error != null
          ? ErrorView(error: _error!, describe: ErrorCodeMapper.describe, onRetry: _load)
          : s == null
          ? const ULoading()
          : _StatsBody(
              stats: s,
              onAnalysis: () => context.push('/courses/${widget.courseId}/activities/${widget.activityId}/item-analysis'),
              onPatterns: () => context.push('/courses/${widget.courseId}/activities/${widget.activityId}/answer-patterns'),
              // A correction changes the statistics, so read them again on the way back.
              onCorrect: () async {
                final away = AwayFromList(ref, widget.courseId);
                await context.push('/courses/${widget.courseId}/activities/${widget.activityId}/corrections');
                if (mounted && away.mayHaveChanged) await _load();
              },
              onStudent: (u) => context.push('/courses/${widget.courseId}/activities/${widget.activityId}/grading?user=$u'),
            ),
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({required this.label, required this.value, required this.valueKey});
  final String label;
  final String value;
  final String valueKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      width: 132,
      child: UObjectCard(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: theme.textTheme.labelMedium),
            const SizedBox(height: 4),
            Text(value, key: ValueKey(valueKey), style: theme.textTheme.titleLarge),
          ],
        ),
      ),
    );
  }
}

class _StatsBody extends StatelessWidget {
  const _StatsBody({
    required this.stats,
    required this.onStudent,
    required this.onAnalysis,
    required this.onPatterns,
    required this.onCorrect,
  });
  final ExamStats stats;
  final VoidCallback onCorrect;
  final VoidCallback onAnalysis;
  final VoidCallback onPatterns;
  final ValueChanged<String> onStudent;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final s = stats;
    final maxBucket = s.distribution.fold<int>(0, (m, d) => d.count > m ? d.count : m);
    String pct(double? r) => r == null ? '–' : '${(r * 100).round()}%';
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 960),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              l10n.examSubmittedOf(s.submittedCount, s.rosterCount),
              key: const ValueKey('exam-stats-submitted'),
              style: theme.textTheme.titleLarge,
            ),
            Text(
              [
                l10n.examTotalPoints(formatScore(s.totalPoints)),
                l10n.examGradedPapers(s.gradedCount),
                l10n.examInProgressPapers(s.inProgressCount),
                l10n.examNotSubmittedPapers(s.notSubmittedCount),
              ].join(' · '),
              style: theme.textTheme.bodyMedium,
            ),
            // T-EXAM-14: results wait for every extension and make-up.
            if (s.pendingWindows.any)
              Text(
                l10n.examStatsPendingWindows(s.pendingWindows.userIds.length),
                key: const ValueKey('exam-stats-pending-windows'),
                style: theme.textTheme.bodyMedium?.copyWith(color: context.appColors.caution),
              ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _Tile(label: l10n.examAverage, value: formatScore(s.average), valueKey: 'exam-stat-average'),
                _Tile(label: l10n.examMedian, value: formatScore(s.median), valueKey: 'exam-stat-median'),
                _Tile(label: l10n.examMax, value: formatScore(s.max), valueKey: 'exam-stat-max'),
                _Tile(label: l10n.examMin, value: formatScore(s.min), valueKey: 'exam-stat-min'),
                _Tile(label: l10n.examStdev, value: formatScore(s.stdev), valueKey: 'exam-stat-stdev'),
              ],
            ),
            const SizedBox(height: 24),
            Text(l10n.examDistribution, style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            Column(
              key: const ValueKey('exam-distribution'),
              children: [
                for (var i = 0; i < s.distribution.length; i++)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(
                      children: [
                        SizedBox(width: 104, child: Text('${formatScore(s.distribution[i].from)}–${formatScore(s.distribution[i].to)}')),
                        Expanded(child: UProgressBar(value: maxBucket == 0 ? 0 : s.distribution[i].count / maxBucket, height: 14)),
                        SizedBox(
                          width: 64,
                          child: Text(
                            l10n.reviewPeople(s.distribution[i].count),
                            key: ValueKey('exam-bucket-$i'),
                            textAlign: TextAlign.end,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 24),
            Text(l10n.examByItem, style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                UButton.secondary(
                  key: const ValueKey('exam-item-analysis'),
                  onPressed: onAnalysis,
                  icon: AppIcons.searchCheck,
                  label: Text(l10n.itemAnalysisTitle),
                ),
                UButton.secondary(
                  key: const ValueKey('exam-answer-patterns'),
                  onPressed: onPatterns,
                  icon: AppIcons.eye,
                  label: Text(l10n.patternsTitle),
                ),
                UButton.secondary(
                  key: const ValueKey('exam-corrections'),
                  onPressed: onCorrect,
                  icon: AppIcons.pencil,
                  label: Text(l10n.corrTitle),
                ),
              ],
            ),
            const SizedBox(height: 12),
            for (var i = 0; i < s.items.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: UObjectRow(
                  key: ValueKey('exam-stat-item-$i'),
                  threeLine: true,
                  title: Text(
                    [
                      l10n.actItemNo(i + 1),
                      actTypeLabel(l10n, s.items[i].type),
                      l10n.examPointsValue(formatScore(s.items[i].points)),
                    ].join(' · '),
                    style: theme.textTheme.labelLarge,
                  ),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      MathText(s.items[i].prompt, maxLines: 2, overflow: TextOverflow.ellipsis),
                      // T-EXAM-13: a drawn item counts only the students who got it.
                      if (s.items[i].drawnCount != null && s.items[i].drawGroup != null)
                        Text(
                          l10n.examStatsDrawn(s.items[i].answeredCount, s.items[i].drawnCount!),
                          key: ValueKey('exam-stat-item-$i-drawn'),
                        ),
                      if (s.items[i].keyed)
                        Text(
                          l10n.examItemCorrect(s.items[i].correctCount ?? 0, pct(s.items[i].correctRate)),
                          key: ValueKey('exam-stat-item-$i-correct'),
                        ),
                      Text(
                        s.items[i].isManual
                            ? l10n.examItemGraded(
                                s.items[i].gradedCount ?? 0,
                                (s.items[i].gradedCount ?? 0) + (s.items[i].ungradedCount ?? 0),
                              )
                            : l10n.examItemCorrect(s.items[i].correctCount ?? 0, pct(s.items[i].correctRate)),
                        key: ValueKey('exam-stat-item-$i-status'),
                      ),
                    ],
                  ),
                  trailing: Text(
                    l10n.examItemAverage(formatScore(s.items[i].averageScore), pct(s.items[i].scoreRate)),
                    key: ValueKey('exam-stat-item-$i-avg'),
                  ),
                ),
              ),
            const SizedBox(height: 20),
            Text(l10n.examByStudent, style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            // UTable scrolls sideways itself.
            UTable(
              key: const ValueKey('exam-students'),
              columns: [
                UColumn(label: l10n.examSeat),
                UColumn(label: l10n.examStudent),
                UColumn(label: l10n.examStatus),
                UColumn(label: l10n.examAutoScore, numeric: true),
                UColumn(label: l10n.examManualScore, numeric: true),
                UColumn(label: l10n.examTotalScore, numeric: true),
              ],
              rows: [
                for (final st in s.students)
                  URowData(
                    key: ValueKey('exam-student-${st.userId}'),
                    onTap: st.submissionId == null ? null : () => onStudent(st.userId),
                    cells: [
                      Text(st.seatNo?.toString() ?? '–'),
                      Text([st.displayName, if (st.studentNo != null) st.studentNo!].join(' ')),
                      Text(
                        [examSubmissionStatusLabel(l10n, st.status), if (st.makeupPending) l10n.examWindowStatePending].join(' · '),
                        key: ValueKey('exam-student-${st.userId}-status'),
                      ),
                      Text(formatScore(st.autoScore)),
                      Text(formatScore(st.manualScore)),
                      Text(formatScore(st.totalScore), key: ValueKey('exam-student-${st.userId}-total')),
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
