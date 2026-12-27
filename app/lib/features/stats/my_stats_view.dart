import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/empty_view.dart';
import '../../shared/widgets/skeleton.dart';
import '../attendance/attendance_labels.dart';
import '../attendance/my_attendance_page.dart' show historyErrorView;
import '../grades/grade_models.dart';
import '../grades/grade_scheme_dialog.dart' show gradeComponentLabel;
import '../grades/grade_whatif.dart';
import '../grades/grades_repository.dart';
import 'my_stats_repository.dart';
import 'stats_models.dart' show formatRate;

/// S-GRD-01: the student's own attendance, answering and correct rates (overall and per chapter), shown
/// in the course "stats" tab — the same place staff read the class numbers.
class MyStatsView extends ConsumerWidget {
  const MyStatsView({super.key, required this.courseId, this.heading = true});
  final String courseId;

  /// The "my statistics" title above the numbers; off when the page around it already carries it.
  final bool heading;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final value = ref.watch(myStatsProvider(courseId));
    void retry() => ref.invalidate(myStatsProvider(courseId));
    // D28: the grade card is always present (placeholder until released, retry on failure), including
    // above the empty and error states of the statistics below it.
    Widget alone(Widget child) => ListView(
      padding: const EdgeInsets.all(16),
      children: [
        MyGradeSection(courseId: courseId),
        const SizedBox(height: 32),
        child,
      ],
    );
    return URefresh(
      onRefresh: () {
        ref.invalidate(myGradeProvider(courseId));
        return ref.refresh(myStatsProvider(courseId).future);
      },
      child: value.when(
        loading: () => const ULoading(),
        error: (e, _) => alone(historyErrorView(context, e, retry)),
        data: (s) => s.isEmpty
            ? alone(
                EmptyView(
                  key: const ValueKey('my-stats-empty'),
                  icon: AppIcons.chartColumn,
                  kind: EmptyKind.ended,
                  message: l10n.myStatsEmpty,
                  hint: l10n.emptyStatsHint,
                ),
              )
            : _Body(stats: s, courseId: courseId, heading: heading),
      ),
    );
  }
}

class _Body extends StatelessWidget {
  const _Body({required this.stats, required this.courseId, this.heading = true});
  final MyStats stats;
  final String courseId;
  final bool heading;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final s = stats;
    return ListView(
      key: const ValueKey('my-stats'),
      padding: const EdgeInsets.all(16),
      children: [
        MyGradeSection(courseId: courseId),
        const SizedBox(height: 16),
        if (heading) ...[Text(l10n.myStats, style: theme.textTheme.titleLarge), const SizedBox(height: 8)],
        LayoutBuilder(
          builder: (context, box) {
            // Cards share the row: as many 260dp+ columns as fit, stretched to fill (one full-width column on phones).
            final cols = ((box.maxWidth + 12) / (260 + 12)).floor().clamp(1, 3);
            final cardWidth = (box.maxWidth - 12 * (cols - 1)) / cols;
            return Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                _RateCard(
                  width: cardWidth,
                  key: const ValueKey('my-stats-attendance'),
                  label: l10n.statsAttendanceRate,
                  rate: s.attendanceRate,
                  detail: [
                    l10n.myStatsAttendedOf(s.closedSessions, s.onTime + s.late),
                    '${l10n.attOnTime} ${s.onTime} · ${l10n.attLate} ${s.late} · ${l10n.attAbsent} ${s.absent} · ${l10n.attLeave} ${s.leave}',
                  ],
                  color: statusColor(context, 'on_time'),
                ),
                _RateCard(
                  width: cardWidth,
                  key: const ValueKey('my-stats-answer'),
                  label: l10n.statsAnswerRate,
                  rate: s.answerRate,
                  detail: [l10n.myStatsAnsweredOf(s.answered, s.totalItems)],
                  color: theme.colorScheme.primary,
                ),
                _RateCard(
                  width: cardWidth,
                  key: const ValueKey('my-stats-correct'),
                  label: l10n.statsCorrectRate,
                  rate: s.correctRate,
                  detail: [l10n.myStatsCorrectOf(s.correct)],
                  color: theme.colorScheme.tertiary,
                ),
              ],
            );
          },
        ),
        if (s.folders.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(l10n.myStatsByFolder, style: theme.textTheme.titleMedium),
          const SizedBox(height: 12),
          for (final f in s.folders)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: UObjectRow(
                key: ValueKey('my-folder-${f.folderId ?? 'none'}'),
                title: Text(f.folderName ?? l10n.statsUnfiled),
                subtitle: Text(l10n.myStatsAnsweredOf(f.answered, f.totalItems)),
                trailing: Text(
                  '${l10n.statsAnswerRate} ${formatRate(f.answerRate)}\n${l10n.statsCorrectRate} ${formatRate(f.correctRate)}',
                  textAlign: TextAlign.end,
                  style: theme.textTheme.bodySmall,
                ),
              ),
            ),
        ],
        const SizedBox(height: 8),
        Text(l10n.statsClosedOnly, style: theme.textTheme.bodyMedium),
      ],
    );
  }
}

class _RateCard extends StatelessWidget {
  const _RateCard({super.key, required this.width, required this.label, required this.rate, required this.detail, required this.color});
  final double width;
  final String label;
  final double? rate;
  final List<String> detail;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      width: width,
      child: UObjectCard(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: theme.textTheme.labelLarge),
            Text(formatRate(rate), style: theme.textTheme.headlineMedium?.numerals),
            const SizedBox(height: 6),
            UProgressBar(value: rate ?? 0, color: color, height: 6),
            const SizedBox(height: 6),
            for (final t in detail) Text(t, style: theme.textTheme.bodyMedium),
          ],
        ),
      ),
    );
  }
}

/// D28/D29: the student's course-grade card in every state — a skeleton while it loads, a placeholder
/// until the teacher releases it, a retry when it cannot be read, and the grade itself once released.
/// The card never disappears, so the grade always has the same place. Used by the statistics view and
/// by the hub's coursework-grade entry.
class MyGradeSection extends ConsumerWidget {
  const MyGradeSection({super.key, required this.courseId});
  final String courseId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    Widget placeholder(String key, String message, {bool retry = false}) => UObjectCard(
      key: ValueKey(key),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.gradeTab, style: theme.textTheme.labelLarge),
          const SizedBox(height: 8),
          Text(message, style: theme.textTheme.bodyMedium),
          if (retry) ...[
            const SizedBox(height: 12),
            UButton.secondary(
              key: const ValueKey('my-grade-retry'),
              compact: true,
              onPressed: () => ref.invalidate(myGradeProvider(courseId)),
              icon: AppIcons.refreshCw,
              label: Text(l10n.retry),
            ),
          ],
        ],
      ),
    );
    return ref
        .watch(myGradeProvider(courseId))
        .when(
          loading: () => UObjectCard(
            key: const ValueKey('my-grade-loading'),
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l10n.gradeTab, style: theme.textTheme.labelLarge),
                const SizedBox(height: 12),
                const SkeletonBox(width: 120, height: 28),
                const SizedBox(height: 12),
                const SkeletonBox(width: 200, height: 12),
              ],
            ),
          ),
          error: (_, _) => placeholder('my-grade-error', l10n.gradeLoadFailed, retry: true),
          data: (state) => switch (state) {
            MyGradeReady(:final grade) => MyGradeCard(grade: grade),
            MyGradeHidden() => placeholder('my-grade-hidden', l10n.gradeNotReleased),
            MyGradeFailed() => placeholder('my-grade-error', l10n.gradeLoadFailed, retry: true),
          },
        );
  }
}

/// T-GRD-08 (student): the weighted total and each weighted component.
class MyGradeCard extends StatelessWidget {
  const MyGradeCard({super.key, required this.grade});
  final MyGrade grade;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return UObjectCard(
      key: const ValueKey('my-grade'),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.gradeTab, style: theme.textTheme.labelLarge),
          Text(formatScore(grade.total), key: const ValueKey('my-grade-total'), style: theme.textTheme.headlineMedium?.numerals),
          if (grade.auditing) Text(l10n.gradeAuditing, key: const ValueKey('my-grade-auditing'), style: theme.textTheme.bodyMedium),
          const SizedBox(height: 8),
          Wrap(
            spacing: 16,
            runSpacing: 4,
            children: [
              for (final c in grade.components.where((c) => c.available))
                Text(
                  '${gradeComponentLabel(l10n, c.key)} ${c.weight}%　${formatRate(grade.scores[c.key])}',
                  style: theme.textTheme.bodySmall,
                ),
            ],
          ),
          // Grade what-if (SDD §22.50.3): not for an auditor, who has no course grade.
          if (!grade.auditing && grade.components.isNotEmpty) ...[
            const SizedBox(height: 8),
            UButton.secondary(
              key: const ValueKey('my-grade-whatif'),
              compact: true,
              onPressed: () => showGradeWhatIf(context, grade),
              label: Text(l10n.gradeWhatIf),
            ),
          ],
        ],
      ),
    );
  }
}
