import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../l10n/gen/app_localizations.dart';
import '../live/activity_actions.dart';
import 'exam_repository.dart';

/// `exam_scores` export of one exam (每生總分與各題得分): format, wait for the job, save the file.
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

/// Staff buttons of a settled exam: grading (T-EXAM-05), statistics (T-EXAM-06) and the score export.
List<Widget> examStaffActions(BuildContext context, WidgetRef ref, {required String courseId, required String activityId}) {
  final l10n = AppLocalizations.of(context);
  return [
    FilledButton.tonalIcon(
      key: const ValueKey('exam-grading'),
      onPressed: () => context.push('/courses/$courseId/activities/$activityId/grading'),
      icon: const Icon(Icons.rate_review_outlined),
      label: Text(l10n.gradingTitle),
    ),
    OutlinedButton.icon(
      key: const ValueKey('exam-stats'),
      onPressed: () => context.push('/courses/$courseId/activities/$activityId/exam-stats'),
      icon: const Icon(Icons.leaderboard_outlined),
      label: Text(l10n.examStatsTitle),
    ),
    OutlinedButton.icon(
      key: const ValueKey('exam-export'),
      onPressed: () => showExamScoresExport(context, ref, courseId: courseId, activityId: activityId),
      icon: const Icon(Icons.file_download_outlined),
      label: Text(l10n.examExportScores),
    ),
  ];
}

/// Console line of a played exam: papers handed in (`exam.submitted`) and, once settled, the staff actions.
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
          if (phase == 'closed') ...examStaffActions(context, ref, courseId: courseId, activityId: activityId),
        ],
      ),
    );
  }
}
