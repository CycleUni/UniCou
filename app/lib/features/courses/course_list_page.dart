import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/layout/breakpoints.dart';
import '../../core/routing/routes.dart';
import '../../core/theme/app_icons.dart';
import '../../core/theme/component_themes.dart';
import '../../core/theme/tokens.dart';
import '../../core/theme/typography.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/paper/paper.dart';
import '../../shared/ui/ui.dart';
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
    // New course: times and join code first (both skippable), then the course.
    context.go(Routes.courseSetup(created.id));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final me = ref.watch(authStateProvider);
    final user = me is SignedIn ? me : null;
    final canCreate = user?.canCreateCourses ?? false;
    final canJoin = user?.canJoinCourses ?? false;
    final courses = ref.watch(coursesProvider);
    // No courses yet: the empty state's button is the one way in, not a second copy in the FAB.
    final empty = courses.hasValue && courses.requireValue.isEmpty;
    // The page's main action: a text button at the end of the head (the empty state has its own).
    final Widget? main = empty
        ? null
        : canCreate
        ? UButton.quiet(
            key: const ValueKey('create-course'),
            onPressed: () => _create(context, ref),
            icon: AppIcons.plus,
            label: Text(l10n.courseCreate),
          )
        : canJoin
        ? UButton.quiet(
            key: const ValueKey('join-course'),
            onPressed: () => context.go(Routes.joinCourse),
            icon: AppIcons.keyRound,
            label: Text(l10n.courseJoin),
          )
        : null;
    return UPage(
      title: Text(l10n.coursesTitle),
      actions: [
        // Teachers get the create action; joining another course (as a student) lives here.
        if (canCreate && canJoin)
          UIconButton(
            key: const ValueKey('join-course-action'),
            tooltip: l10n.courseJoin,
            icon: AppIcons.keyRound,
            onPressed: () => context.go(Routes.joinCourse),
          ),
        UIconButton(
          key: const ValueKey('go-archived'),
          tooltip: l10n.archivedCoursesTitle,
          icon: AppIcons.archive,
          onPressed: () => context.go(Routes.archivedCourses),
        ),
        ?main,
      ],
      body: URefresh(
        onRefresh: () => ref.refresh(coursesProvider.future),
        child: AsyncView(
          value: courses,
          loading: const SkeletonList(),
          onRetry: () => ref.invalidate(coursesProvider),
          describeError: ErrorCodeMapper.describe,
          isEmpty: (list) => list.isEmpty,
          empty: EmptyView(
            key: const ValueKey('courses-empty'),
            icon: AppIcons.graduationCap,
            message: canCreate ? l10n.coursesEmptyTeacher : (canJoin ? l10n.coursesEmptyStudent : l10n.coursesEmptyOther),
            action: canCreate
                ? UButton(onPressed: () => _create(context, ref), label: Text(l10n.courseCreateFirst))
                : canJoin
                ? UButton(onPressed: () => context.go(Routes.joinCourse), label: Text(l10n.courseJoin))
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

/// Responsive grid of [CourseCard]s: one column on phones, more as the window widens. Cards in one row
/// share the tallest card's height, so the grid reads as clean rows rather than a ragged wall.
class CourseCardGrid extends StatelessWidget {
  const CourseCardGrid({super.key = const ValueKey('course-cards'), required this.courses, this.archived = false});
  final List<CourseSummary> courses;

  /// Archived list: greyed spines and the archive date instead of meeting times.
  final bool archived;

  static const _gap = 12.0;
  static const _maxCell = 360.0;

  @override
  Widget build(BuildContext context) {
    final compact = WindowSize.of(context) == WindowSize.compact;
    final side = compact ? 16.0 : 24.0;
    // A role tag on every card says nothing when they are all the same (a teacher's own courses).
    final showRole = courses.map((c) => c.role).toSet().length > 1;
    return LayoutBuilder(
      builder: (context, box) {
        final inner = box.maxWidth - 2 * side;
        final cols = ((inner + _gap) / (_maxCell + _gap)).ceil().clamp(1, 12);
        final rows = (courses.length / cols).ceil();
        return ListView.separated(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(side, 16, side, 96),
          itemCount: rows,
          separatorBuilder: (_, _) => const SizedBox(height: _gap),
          itemBuilder: (context, r) => IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var k = 0; k < cols; k++) ...[
                  if (k > 0) const SizedBox(width: _gap),
                  Expanded(
                    child: r * cols + k < courses.length
                        ? CourseCard(
                            key: ValueKey(archived ? 'archived-${courses[r * cols + k].id}' : 'course-card-${courses[r * cols + k].id}'),
                            course: courses[r * cols + k],
                            showRole: showRole,
                          )
                        : const SizedBox.shrink(),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

/// One course: a spine in the course's colour (same as its timetable blocks) and, left-aligned, the title,
/// the semester (and instructor for students and TAs), then the meeting times at the foot. Tags only when
/// they tell something apart: the role (when roles are mixed) and "hidden from students". Archived courses
/// go grey and show the archive date.
class CourseCard extends StatelessWidget {
  const CourseCard({super.key, required this.course, this.showRole = true});
  final CourseSummary course;
  final bool showRole;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = context.appColors;
    final c = course;
    final meetings = courseMeetingsLine(l10n, c.meetings);
    final archived = c.isArchived;
    final footIcon = archived ? AppIcons.archive : (meetings == null ? AppIcons.calendarX : AppIcons.clock);
    final footText = archived
        ? l10n.courseArchivedOn(DateFormat('yyyy-MM-dd').format(DateTime.fromMillisecondsSinceEpoch(c.archivedAt!)))
        : (meetings ?? l10n.courseNoMeetings);
    // No meetings yet: a quiet hint, not a line as loud as real times.
    final footColor = (archived || meetings == null) ? colors.muted : colors.inkSoft;
    // Students and TAs see who teaches it; the owner knows.
    final ownerName = c.ownerName?.trim();
    final instructor = (c.role != CourseRole.owner && ownerName != null && ownerName.isNotEmpty)
        ? '${l10n.courseInstructor} $ownerName'
        : null;
    final semester = c.semester;
    final subtitle = [if (semester != null && semester.isNotEmpty) semester, ?instructor].join(' · ');
    final tags = [
      if (showRole) PaperTag(courseRoleLabel(l10n, c.role), variant: archived ? PaperTagVariant.muted : PaperTagVariant.normal),
      if (!c.visibleToStudents) PaperTag(l10n.courseHiddenFromStudents, icon: AppIcons.eyeOff, variant: PaperTagVariant.muted),
    ];
    final radius = BorderRadius.circular(AppRadius.cover);
    final shape = appCardShape(colors, interactive: !archived, lineWidth: context.ruleWidth, radius: AppRadius.cover);
    return UTappable(
      onTap: () => context.go(Routes.course(c.id)),
      builder: (context, s) {
        final active = s.contains(WidgetState.pressed) || s.contains(WidgetState.hovered) || s.contains(WidgetState.focused);
        return DecoratedBox(
          decoration: ShapeDecoration(
            color: colors.card,
            shape: active ? shape.copyWith(side: shape.side.copyWith(color: colors.accent)) : shape,
          ),
          child: ClipRRect(
            borderRadius: radius,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                CourseSpine(color: archived ? colors.lineStrong : courseHue(c.id).spineOf(theme.brightness), width: 6),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          c.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: AppTypography.serifStyle(18, archived ? colors.muted : colors.ink, height: 1.3),
                        ),
                        if (subtitle.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall!.copyWith(color: archived ? colors.muted : colors.inkSoft),
                          ),
                        ],
                        if (tags.isNotEmpty) ...[const SizedBox(height: 8), Wrap(spacing: 6, runSpacing: 6, children: tags)],
                        const Spacer(),
                        const SizedBox(height: 12),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: const EdgeInsets.only(top: 1),
                              child: Icon(footIcon, size: 15, color: colors.muted),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                footText,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall!.copyWith(color: footColor),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
