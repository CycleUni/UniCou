import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../live/activity_actions.dart';
import '../seb/seb_settings_button.dart';
import 'exam_monitor_page.dart';
import 'exam_repository.dart';
import 'exam_windows.dart';

/// `exam_scores` export of one exam (each student's total and per-question scores): format, wait for the job, save the file.
Future<void> showExamScoresExport(BuildContext context, WidgetRef ref, {required String courseId, required String activityId}) {
  final key = const Uuid().v7();
  return showActivityExport(
    context,
    courseId: courseId,
    activityId: activityId,
    title: AppLocalizations.of(context).examExportScores,
    start: (format) => ref.read(examRepositoryProvider).exportScores(courseId, activityId, format: format, idempotencyKey: key),
  );
}

/// Staff buttons of a settled exam: grading (T-EXAM-05), statistics (T-EXAM-06), the proctoring log
/// (T-EXAM-09; only when proctoring is on, T-EXAM-11) and the score export.
List<Widget> examStaffActions(
  BuildContext context,
  WidgetRef ref, {
  required String courseId,
  required String activityId,
  bool monitor = false,
}) {
  final l10n = AppLocalizations.of(context);
  return [
    UButton(
      key: const ValueKey('exam-grading'),
      onPressed: () => context.push('/courses/$courseId/activities/$activityId/grading'),
      icon: AppIcons.messageSquareQuote,
      label: Text(l10n.gradingTitle),
    ),
    UButton.secondary(
      key: const ValueKey('exam-stats'),
      onPressed: () => context.push('/courses/$courseId/activities/$activityId/exam-stats'),
      icon: AppIcons.trophy,
      label: Text(l10n.examStatsTitle),
    ),
    if (monitor)
      UButton.secondary(
        key: const ValueKey('exam-monitor'),
        onPressed: () => context.push('/courses/$courseId/activities/$activityId/monitor'),
        icon: AppIcons.eye,
        label: Text(l10n.examMonitorTitle),
      ),
    examWindowsButton(context, courseId: courseId, activityId: activityId),
    UButton.secondary(
      key: const ValueKey('exam-export'),
      onPressed: () => showExamScoresExport(context, ref, courseId: courseId, activityId: activityId),
      icon: AppIcons.download,
      label: Text(l10n.examExportScores),
    ),
  ];
}

/// T-EXAM-14 individual windows: the windows page of an exam.
Widget examWindowsButton(BuildContext context, {required String courseId, required String activityId}) => UButton.secondary(
  key: const ValueKey('exam-windows'),
  onPressed: () => context.push('/courses/$courseId/activities/$activityId/windows'),
  icon: AppIcons.timer,
  label: Text(AppLocalizations.of(context).examWindowsTitle),
);

/// Console line of a played exam: papers handed in (`exam.submitted`), the proctoring summary while it is
/// being written (T-EXAM-09; only when on, T-EXAM-11) and, once settled, the staff actions.
class ExamConsoleBar extends ConsumerWidget {
  const ExamConsoleBar({
    super.key,
    required this.courseId,
    required this.activityId,
    required this.phase,
    this.submittedCount,
    this.rosterCount,
  });

  final String courseId;
  final String activityId;
  final String phase;
  final int? submittedCount;
  final int? rosterCount;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final n = submittedCount;
    // T-EXAM-11: the proctoring entry points only when it is on for this exam.
    final monitor = ref.watch(examMonitorProvider((courseId: courseId, activityId: activityId))).value?.enabled ?? false;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (n != null)
            Text(
              rosterCount == null ? l10n.examSubmittedCount(n) : l10n.examSubmittedOf(n, rosterCount!),
              key: const ValueKey('exam-submitted-count'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
          SebSettingsButton(courseId: courseId, activityId: activityId),
          if (phase == 'closed') ...examStaffActions(context, ref, courseId: courseId, activityId: activityId, monitor: monitor),
          if (phase == 'open' && monitor) ExamMonitorSummary(courseId: courseId, activityId: activityId),
          // T-EXAM-14: individual time in any phase (set before, extend during, make-ups after).
          if (phase != 'closed') examWindowsButton(context, courseId: courseId, activityId: activityId),
          ExamWindowsConsoleSummary(courseId: courseId, activityId: activityId),
        ],
      ),
    );
  }
}
