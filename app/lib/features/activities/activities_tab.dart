import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/realtime/live_controller.dart';
import '../../core/routing/routes.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/paging/paged.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/empty_view.dart';
import '../courses/course_models.dart';
import '../courses/courses_repository.dart';
import '../live/student_answer.dart';
import 'activities_repository.dart';
import 'activity_labels.dart';
import 'activity_models.dart';
import 'question_bank_page.dart';

/// Course "questions" tab: the question bank for staff, the list of played questions for students.
class ActivitiesTab extends ConsumerWidget {
  const ActivitiesTab({super.key, required this.courseId});
  final String courseId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final role = ref.watch(courseProvider(courseId)).value?.role;
    return role == null
        ? const Center(child: USpinner())
        : (role.isStaff ? QuestionBankPage(courseId: courseId) : StudentActivitiesList(courseId: courseId));
  }
}

/// `/courses/{cid}/activities/{aid}`: the editor for staff, the answer / result for students.
class ActivityRoutePage extends ConsumerWidget {
  const ActivityRoutePage({super.key, required this.courseId, required this.activityId});
  final String courseId;
  final String activityId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final role = ref.watch(courseProvider(courseId)).value?.role;
    if (role == null) return const UPage(body: Center(child: USpinner()));
    return role.isStaff
        ? ActivityEditorPage(courseId: courseId, activityId: activityId)
        : StudentActivityPage(courseId: courseId, activityId: activityId);
  }
}

/// Questions a student can see: the ones playing, plus closed ones when the course keeps history.
class StudentActivitiesList extends ConsumerStatefulWidget {
  const StudentActivitiesList({super.key, required this.courseId});
  final String courseId;

  @override
  ConsumerState<StudentActivitiesList> createState() => _StudentActivitiesListState();
}

class _StudentActivitiesListState extends ConsumerState<StudentActivitiesList> {
  late final PagedController<Activity> _list = PagedController(
    (cursor) => ref.read(activitiesRepositoryProvider).list(widget.courseId, cursor: cursor),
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
    // Exams have their own list (測驗); this one keeps questions, sets and peer reviews.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        URow(
          key: const ValueKey('student-exams-entry'),
          leading: const Icon(AppIcons.fileQuestionMark),
          title: Text(l10n.examsTitle),
          trailing: const Icon(AppIcons.chevronRight),
          onTap: () => context.go(Routes.exams(widget.courseId)),
        ),
        Expanded(child: _listView(context, l10n)),
      ],
    );
  }

  Widget _listView(BuildContext context, AppLocalizations l10n) {
    return PagedListView<Activity>(
      controller: _list,
      padding: EdgeInsets.zero,
      filter: (a) => a.kind != 'exam',
      empty: EmptyView(key: const ValueKey('student-activities-empty'), icon: AppIcons.fileQuestionMark, message: l10n.actStudentEmpty),
      itemBuilder: (context, a) => URow(
        key: ValueKey('activity-${a.id}'),
        leading: Icon(actIcon(a)),
        title: Text(a.title, maxLines: 2, overflow: TextOverflow.ellipsis),
        subtitle: Text([actKindLabel(l10n, a), actStatusLabel(l10n, a.status)].join(' · ')),
        trailing: a.status == 'open' ? const Icon(AppIcons.zap) : null,
        onTap: () => a.status == 'open'
            ? context.go('/courses/${widget.courseId}/live')
            : context.push('/courses/${widget.courseId}/activities/${a.id}'),
      ),
    );
  }
}
