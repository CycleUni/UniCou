import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/routing/routes.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/error_view.dart';
import '../activities/question_bank_page.dart' show ActivityEditorPage;
import '../courses/course_models.dart';
import '../courses/courses_repository.dart';
import '../live/student_answer.dart' show StudentActivityView;
import '../seb/seb_gate.dart';
import '../seb/seb_lock.dart';
import 'exam_entry.dart';
import 'exam_head.dart';

/// An exam on its own full-screen page (no course frame), behind the exam-security gate. Opened from the Live
/// page, Home or the activity list; Safe Exam Browser and Take a Test start here. Staff get the activity itself.
class ExamPage extends ConsumerWidget {
  const ExamPage({super.key, required this.courseId, required this.activityId, this.backTab = 'live'});
  final String courseId;
  final String activityId;

  /// The course tab back returns to when there is nothing to pop (live, or exams).
  final String backTab;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final course = ref.watch(courseProvider(courseId));
    final role = course.value?.role;
    if (role == null) {
      // D7: a failed role load is an error with a retry and a way back (as in CourseRoleGate), never a spinner
      // that never ends. The back button is there while loading too.
      return UPage(
        key: const ValueKey('exam-role-gate'),
        title: Text(l10n.examPageTitle),
        showTitle: false,
        leading: UBackButton(key: const ValueKey('exam-back'), onPressed: () => context.go(Routes.courseTab(courseId, backTab))),
        body: course.hasError
            ? ErrorView(
                subject: l10n.examPageTitle,
                error: course.error!,
                describe: ErrorCodeMapper.describe,
                onRetry: () => ref.invalidate(courseProvider(courseId)),
              )
            : const Center(child: USpinner()),
      );
    }
    if (role.isStaff) return ActivityEditorPage(key: ValueKey(activityId), courseId: courseId, activityId: activityId);
    // Inside Safe Exam Browser the App stays on this exam: back means leaving SEB (seb_lock.dart).
    final lock = ref.watch(sebLockProvider);
    void back() => lock != null ? confirmLeaveSeb(context, ref) : context.go(Routes.courseTab(courseId, backTab));
    // Exam in progress: question text is not selectable/copyable (root SelectionArea in app.dart
    // is opted out here). Staff above keep selection in the editor.
    return SelectionContainer.disabled(
      child: ExamHeadPage(
        key: const ValueKey('exam-page'),
        name: l10n.examPageTitle,
        // Opened with `go` (the address is the exam's, so a reload stays here): back goes to the tab it came from (live or exams).
        leading: UBackButton(key: const ValueKey('exam-back'), onPressed: back),
        actions: [
          if (lock != null && lock.openBook && lock.activityId == activityId)
            UButton.quiet(
              key: const ValueKey('seb-materials'),
              onPressed: () => context.go(Routes.courseTab(courseId, 'announcements')),
              label: Text(l10n.sebOpenBookMaterials),
            ),
        ],
        body: SebGate(
          activityId: activityId,
          child: ExamEntryGate(
            key: ValueKey(activityId),
            courseId: courseId,
            activityId: activityId,
            onLeave: back,
            child: StudentActivityView(courseId: courseId, activityId: activityId),
          ),
        ),
      ),
    );
  }
}
