import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/realtime/live_controller.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/paging/paged.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/empty_view.dart';
import '../courses/course_models.dart';
import '../courses/course_role_gate.dart';
import '../live/student_answer.dart';
import 'activities_repository.dart';
import 'activity_labels.dart';
import 'activity_models.dart';
import 'live_rows.dart';
import 'question_bank_page.dart';

/// Course "questions" tab: the question bank for staff, the list of played questions for students.
class ActivitiesTab extends ConsumerWidget {
  const ActivitiesTab({super.key, required this.courseId, this.base = 'activities'});
  final String courseId;

  /// The page the list is on, below the course: a result opens under it, so back returns to the list.
  final String base;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return CourseRoleGate(
      courseId: courseId,
      builder: (role) => role.isStaff ? QuestionBankPage(courseId: courseId) : StudentActivitiesList(courseId: courseId, base: base),
    );
  }
}

/// `/courses/{cid}/activities/{aid}`: the editor for staff, the answer / result for students.
class ActivityRoutePage extends ConsumerWidget {
  const ActivityRoutePage({super.key, required this.courseId, required this.activityId});
  final String courseId;
  final String activityId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return CourseRoleGate(
      courseId: courseId,
      loading: UPage(title: Text(AppLocalizations.of(context).tabActivities), showTitle: false, body: const ULoading()),
      builder: (role) => role.isStaff
          // Keyed: from one question's address to another's (a link, the browser's back) is a new page, not the old state.
          ? ActivityEditorPage(key: ValueKey(activityId), courseId: courseId, activityId: activityId)
          : StudentActivityPage(key: ValueKey(activityId), courseId: courseId, activityId: activityId),
    );
  }
}

/// Questions a student can see: the ones playing, plus closed ones when the course keeps history.
class StudentActivitiesList extends ConsumerStatefulWidget {
  const StudentActivitiesList({super.key, required this.courseId, this.base = 'activities'});
  final String courseId;
  final String base;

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

  void _reload() => spreadFetch(_reloadNow);

  void _reloadNow() {
    if (mounted) _list.reload();
  }

  @override
  void dispose() {
    _list.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    // Every student of the class hears an activity open or settle at once: the push patches the row.
    listenLiveRows(ref, widget.courseId, _list, keeps: (k) => k != 'exam', reload: _reload);
    // Exams have their own tab; this list keeps questions, sets and peer reviews.
    return PagedListView<Activity>(
      controller: _list,
      // Object cards: 16 px page margin, 12 px between objects (no ruled lines).
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 88),
      filter: (a) => a.kind != 'exam',
      // D22: students cannot create questions; the empty state states what will appear instead.
      empty: EmptyView(
        key: const ValueKey('student-activities-empty'),
        icon: AppIcons.fileQuestionMark,
        message: l10n.actStudentEmpty,
        hint: l10n.emptyStudentActHint,
      ),
      itemBuilder: (context, a) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: UObjectRow(
          key: ValueKey('activity-${a.id}'),
          leading: Icon(actIcon(a)),
          title: Text(a.title, maxLines: 2, overflow: TextOverflow.ellipsis),
          subtitle: Text([actKindLabel(l10n, a), actStatusLabel(l10n, a.status)].join(' · ')),
          trailing: a.status == 'open' ? const Icon(AppIcons.zap) : null,
          // `go`, not `push`: from a page above the course frame, a pushed page of the frame came up blank.
          onTap: () => context.go('/courses/${widget.courseId}/${a.status == 'open' ? 'live' : '${widget.base}/${a.id}'}'),
        ),
      ),
    );
  }
}
