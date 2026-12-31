import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/action_bar.dart';
import '../live/activity_actions.dart';
import '../seb/seb_settings_button.dart';
import 'exam_appeals_page.dart';
import 'exam_monitor_page.dart';
import 'exam_repository.dart';
import 'exam_windows.dart';

/// `exam_scores` export of one exam (each student's total and per-question scores): format, wait for the job, save the file.
Future<void> showExamScoresExport(
  BuildContext context,
  WidgetRef ref, {
  required String courseId,
  required String activityId,
  int? version,
}) {
  final key = const Uuid().v7();
  return showActivityExport(
    context,
    courseId: courseId,
    activityId: activityId,
    title: AppLocalizations.of(context).examExportScores,
    start: (format) =>
        ref.read(examRepositoryProvider).exportScores(courseId, activityId, format: format, idempotencyKey: key, version: version),
  );
}

/// An exam in the console: papers handed in (`exam.submitted`), the proctoring summary while it is being written
/// (T-EXAM-09; only when on, T-EXAM-11), and the group of exam pages (grading and statistics once it is settled).
class ExamConsoleBar extends ConsumerWidget {
  const ExamConsoleBar({
    super.key,
    required this.courseId,
    required this.activityId,
    required this.phase,
    this.submittedCount,
    this.rosterCount,
    this.showGrading = true,
    this.showSubmittedCount = true,
    this.onBeforeNavigate,
  });

  final String courseId;
  final String activityId;
  final String phase;
  final int? submittedCount;
  final int? rosterCount;

  /// False on compact phones where the grading button sits in the bottom bar.
  final bool showGrading;

  /// False when the compact status row already displays the submitted count.
  final bool showSubmittedCount;

  /// Called before navigating or opening a dialog from inside a modal sheet.
  final VoidCallback? onBeforeNavigate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final n = submittedCount;
    // T-EXAM-11: the proctoring entry points only when it is on for this exam.
    final monitor = ref.watch(examMonitorProvider((courseId: courseId, activityId: activityId))).value?.enabled ?? false;
    final page = '/courses/$courseId/activities/$activityId';
    final closed = phase == 'closed';
    void go(String location) {
      onBeforeNavigate?.call();
      unawaited(context.push(location));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (showSubmittedCount && n != null)
              Text(
                rosterCount == null ? l10n.examSubmittedCount(n) : l10n.examSubmittedOf(n, rosterCount!),
                key: const ValueKey('exam-submitted-count'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
            if (phase == 'open' && monitor) ExamMonitorSummary(courseId: courseId, activityId: activityId),
            ExamWindowsConsoleSummary(courseId: courseId, activityId: activityId),
          ],
        ),
        const SizedBox(height: 8),
        ActionGroup(
          label: l10n.groupExam,
          children: [
            if (closed) ...[
              // T-EXAM-05, T-EXAM-06.
              if (showGrading)
                UButton(
                  key: const ValueKey('exam-grading'),
                  onPressed: () => go('$page/grading'),
                  icon: AppIcons.messageSquareQuote,
                  label: Text(l10n.gradingTitle),
                ),
              UButton.secondary(
                key: const ValueKey('exam-stats'),
                onPressed: () => go('$page/exam-stats'),
                icon: AppIcons.trophy,
                label: Text(l10n.examStatsTitle),
              ),
              // SDD §22.58.7: with how many wait for an answer.
              ExamAppealsButton(courseId: courseId, activityId: activityId, onPressed: () => go('$page/appeals')),
              // T-EXAM-09; only when proctoring is on (T-EXAM-11).
              if (monitor)
                UButton.secondary(
                  key: const ValueKey('exam-monitor'),
                  onPressed: () => go('$page/monitor'),
                  icon: AppIcons.eye,
                  label: Text(l10n.examMonitorTitle),
                ),
            ],
            // T-EXAM-14: individual time in any phase (set before, extend during, make-ups after).
            UButton.secondary(
              key: const ValueKey('exam-windows'),
              onPressed: () => go('$page/windows'),
              icon: AppIcons.timer,
              label: Text(l10n.examWindowsTitle),
            ),
            SebSettingsButton(courseId: courseId, activityId: activityId),
          ],
        ),
      ],
    );
  }
}
