import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/routing/routes.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../activities/question_bank_page.dart' show ActivityEditorPage;
import '../courses/course_models.dart';
import '../courses/courses_repository.dart';
import '../live/student_answer.dart' show StudentActivityView;
import '../seb/seb_gate.dart';
import '../seb/seb_lock.dart';

/// An exam on its own full-screen page (no course frame), behind the exam-security gate. Opened from the Live
/// page, Home or the activity list; Safe Exam Browser and Take a Test start here. Staff get the activity itself.
class ExamPage extends ConsumerWidget {
  const ExamPage({super.key, required this.courseId, required this.activityId, this.backTab = 'live'});
  final String courseId;
  final String activityId;

  /// The course tab back returns to when there is nothing to pop (live, or 測驗).
  final String backTab;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final role = ref.watch(courseProvider(courseId)).value?.role;
    if (role == null) return const UPage(body: Center(child: USpinner()));
    if (role.isStaff) return ActivityEditorPage(courseId: courseId, activityId: activityId);
    final l10n = AppLocalizations.of(context);
    // Inside Safe Exam Browser the App stays on this exam: back means leaving SEB (seb_lock.dart).
    final lock = ref.watch(sebLockProvider);
    return UPage(
      key: const ValueKey('exam-page'),
      title: Text(l10n.examPageTitle),
      // Opened with `go` (the address is the exam's, so a reload stays here): back goes to the tab it came from (live or 測驗).
      leading: UBackButton(
        key: const ValueKey('exam-back'),
        onPressed: () => lock != null ? confirmLeaveSeb(context, ref) : context.go(Routes.courseTab(courseId, backTab)),
      ),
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
        child: StudentActivityView(courseId: courseId, activityId: activityId),
      ),
    );
  }
}
