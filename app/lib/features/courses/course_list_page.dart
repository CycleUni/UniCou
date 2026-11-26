import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/layout/breakpoints.dart';
import '../../core/routing/routes.dart';
import '../../core/theme/app_colors.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/paper/paper.dart';
import '../../shared/widgets/async_view.dart';
import '../../shared/widgets/empty_view.dart';
import '../../shared/widgets/skeleton.dart';
import '../attendance/attendance_labels.dart' show weekdayLabel;
import '../timetable/course_colors.dart';
import 'course_form_dialog.dart';
import 'course_models.dart';
import 'courses_repository.dart';
import 'meetings_editor.dart' show meetingPeriods;

String courseRoleLabel(AppLocalizations l10n, CourseRole r) => switch (r) {
  CourseRole.owner => l10n.courseRoleOwner,
  CourseRole.ta => l10n.courseRoleTa,
  CourseRole.student => l10n.courseRoleStudent,
};

/// S-CRS-02 / T-CRS-01: my courses as a card grid on every size (more columns as the window widens).
class CourseListPage extends ConsumerWidget {
  const CourseListPage({super.key});

  Future<void> _create(BuildContext context, WidgetRef ref) async {
    final created = await showCourseFormDialog(context);
    if (created == null || !context.mounted) return;
    ref.invalidate(coursesProvider);
    context.go(Routes.course(created.id));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final me = ref.watch(authStateProvider);
    final user = me is SignedIn ? me : null;
    final canCreate = user?.canCreateCourses ?? false;
    final canJoin = user?.canJoinCourses ?? false;
    final courses = ref.watch(coursesProvider);
    final Widget? fab = canCreate
        ? FloatingActionButton.extended(
            key: const ValueKey('create-course'),
            onPressed: () => _create(context, ref),
            icon: const Icon(Icons.add),
            label: Text(l10n.courseCreate),
          )
        : canJoin
        ? FloatingActionButton.extended(
            key: const ValueKey('join-course'),
            onPressed: () => context.go(Routes.joinCourse),
            icon: const Icon(Icons.vpn_key_outlined),
            label: Text(l10n.courseJoin),
          )
        : null;
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.coursesTitle),
        actions: [
          // Teachers get the create FAB; joining another course (as a student) lives here.
          if (canCreate && canJoin)
            IconButton(
              key: const ValueKey('join-course-action'),
              tooltip: l10n.courseJoin,
              icon: const Icon(Icons.vpn_key_outlined),
              onPressed: () => context.go(Routes.joinCourse),
            ),
          IconButton(
            key: const ValueKey('go-archived'),
            tooltip: l10n.archivedCoursesTitle,
            icon: const Icon(Icons.archive_outlined),
            onPressed: () => context.go(Routes.archivedCourses),
          ),
        ],
      ),
      floatingActionButton: fab,
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(coursesProvider.future),
        child: AsyncView(
          value: courses,
          loading: const SkeletonList(),
          onRetry: () => ref.invalidate(coursesProvider),
          describeError: ErrorCodeMapper.describe,
          isEmpty: (list) => list.isEmpty,
          empty: EmptyView(
            key: const ValueKey('courses-empty'),
            icon: Icons.school_outlined,
            message: canCreate ? l10n.coursesEmptyTeacher : (canJoin ? l10n.coursesEmptyStudent : l10n.coursesEmptyOther),
            action: canCreate
                ? FilledButton(onPressed: () => _create(context, ref), child: Text(l10n.courseCreateFirst))
                : canJoin
                ? FilledButton(onPressed: () => context.go(Routes.joinCourse), child: Text(l10n.courseJoin))
                : null,
          ),
          data: (list) => CourseCardGrid(courses: list),
        ),
      ),
    );
  }
}

/// 週二 第3–4節 · 週四 第2節 (no times: the card is short), or null without meetings.
String? courseMeetingsLine(AppLocalizations l, List<CourseMeeting> meetings) {
  if (meetings.isEmpty) return null;
  return meetings.map((m) => '${l.weekdayFull(weekdayLabel(l, m.weekday))} ${meetingPeriods(l, m)}').join(' · ');
}

/// Responsive grid of [CourseCard]s: one column on phones, more as the window widens. Cards are as tall
/// as their content (a wrap of fixed-width cells, not fixed-height grid tiles).
class CourseCardGrid extends StatelessWidget {
  const CourseCardGrid({super.key = const ValueKey('course-cards'), required this.courses, this.archived = false});
  final List<CourseSummary> courses;

  /// Archived list: greyed covers and the archive date instead of meeting times.
  final bool archived;

  static const _gap = 16.0;
  static const _maxCell = 360.0;

  @override
  Widget build(BuildContext context) {
    final compact = WindowSize.of(context) == WindowSize.compact;
    final side = compact ? 16.0 : 24.0;
    return LayoutBuilder(
      builder: (context, box) {
        final inner = box.maxWidth - 2 * side;
        final cols = ((inner + _gap) / (_maxCell + _gap)).ceil().clamp(1, 12);
        final cell = (inner - _gap * (cols - 1)) / cols;
        return SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(side, 16, side, 96),
          child: Wrap(
            spacing: _gap,
            runSpacing: _gap,
            children: [
              for (final c in courses)
                SizedBox(
                  width: cell,
                  child: CourseCard(key: ValueKey(archived ? 'archived-${c.id}' : 'course-card-${c.id}'), course: c),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// One course as a [CourseCover]: spine in the course's colour (same as its timetable blocks), the title
/// between two rules, the semester below; at the foot the meeting times and tags for the role (and "hidden
/// from students"). Archived courses go grey.
class CourseCard extends StatelessWidget {
  const CourseCard({super.key, required this.course});
  final CourseSummary course;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final c = course;
    final meetings = courseMeetingsLine(l10n, c.meetings);
    final archived = c.isArchived;
    final hue = courseHue(c.id);
    final footIcon = archived ? Icons.archive_outlined : (meetings == null ? Icons.event_busy_outlined : Icons.schedule_outlined);
    final footText = archived
        ? l10n.courseArchivedOn(DateFormat('yyyy-MM-dd').format(DateTime.fromMillisecondsSinceEpoch(c.archivedAt!)))
        : (meetings ?? l10n.courseNoMeetings);
    final muted = context.appColors.muted;
    // Students and TAs see who teaches it; the owner knows.
    final ownerName = c.ownerName?.trim();
    final instructor = (c.role != CourseRole.owner && ownerName != null && ownerName.isNotEmpty)
        ? '${l10n.courseInstructor} $ownerName'
        : null;
    final semester = c.semester;
    final subtitle = [if (semester != null && semester.isNotEmpty) semester, ?instructor].join(' · ');
    return CourseCover(
      title: c.title,
      spine: hue.spineOf(theme.brightness),
      subtitle: subtitle.isEmpty ? null : subtitle,
      archived: archived,
      onTap: () => context.go(Routes.course(c.id)),
      footer: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(footIcon, size: 16, color: muted),
              const SizedBox(width: 6),
              Expanded(
                child: Text(footText, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              PaperTag(courseRoleLabel(l10n, c.role), variant: archived ? PaperTagVariant.muted : PaperTagVariant.normal),
              if (!c.visibleToStudents)
                PaperTag(l10n.courseHiddenFromStudents, icon: Icons.visibility_off_outlined, variant: PaperTagVariant.muted),
            ],
          ),
        ],
      ),
    );
  }
}
