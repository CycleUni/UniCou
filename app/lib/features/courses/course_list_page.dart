import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/l10n/date_text.dart';
import '../../core/layout/breakpoints.dart';
import '../../core/routing/routes.dart';
import '../../core/theme/app_icons.dart';
import '../../core/theme/typography.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/paper/paper.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/async_view.dart';
import '../../shared/widgets/empty_view.dart';
import '../../shared/widgets/skeleton.dart';
import '../attendance/attendance_labels.dart' show weekdayLabel;
import '../onboarding/onboarding_card.dart';
import '../timetable/course_colors.dart';
import 'course_form_dialog.dart';
import 'course_models.dart';
import 'course_new_badge.dart';
import 'courses_repository.dart';
import 'meetings_editor.dart' show meetingPeriods;

String courseRoleLabel(AppLocalizations l10n, CourseRole r) => switch (r) {
  CourseRole.owner => l10n.courseRoleOwner,
  CourseRole.ta => l10n.courseRoleTa,
  CourseRole.student => l10n.courseRoleStudent,
};

/// S-CRS-02 / T-CRS-01: my courses as a ruled list, one course per line.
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
    // One "+" in the head; what it adds depends on what this account may do: a menu when it can both create
    // and join, straight to the one it can otherwise. None while empty (the empty state has its own button).
    final Widget? add = empty
        ? null
        : canCreate && canJoin
        ? UMenuButton<String>(
            key: const ValueKey('course-add'),
            icon: AppIcons.plus,
            tooltip: '${l10n.courseCreate} / ${l10n.courseJoin}',
            items: [
              UMenuItem(key: const ValueKey('create-course'), value: 'create', icon: AppIcons.plus, label: l10n.courseCreate),
              UMenuItem(key: const ValueKey('join-course'), value: 'join', icon: AppIcons.keyRound, label: l10n.courseJoin),
            ],
            onSelected: (v) => v == 'create' ? _create(context, ref) : context.go(Routes.joinCourse),
          )
        : canCreate
        ? UIconButton(
            key: const ValueKey('create-course'),
            tooltip: l10n.courseCreate,
            icon: AppIcons.plus,
            onPressed: () => _create(context, ref),
          )
        : canJoin
        ? UIconButton(
            key: const ValueKey('join-course'),
            tooltip: l10n.courseJoin,
            icon: AppIcons.plus,
            onPressed: () => context.go(Routes.joinCourse),
          )
        : null;
    return UPage(
      title: Text(l10n.coursesTitle),
      actions: [
        if (canCreate && ref.watch(onboardingHiddenProvider) && ownCourses(courses.value ?? const []).length <= 1)
          UIconButton(
            key: const ValueKey('onboarding-show'),
            tooltip: l10n.onboardingShow,
            icon: AppIcons.circleQuestionMark,
            onPressed: () => ref.read(onboardingHiddenProvider.notifier).reopen(),
          ),
        UIconButton(
          key: const ValueKey('go-archived'),
          tooltip: l10n.archivedCoursesTitle,
          icon: AppIcons.archive,
          onPressed: () => context.go(Routes.archivedCourses),
        ),
        ?add,
      ],
      body: URefresh(
        onRefresh: () => ref.refresh(coursesProvider.future),
        child: AsyncView(
          value: courses,
          loading: const SkeletonList(),
          onRetry: () => ref.invalidate(coursesProvider),
          describeError: ErrorCodeMapper.describe,
          isEmpty: (list) => list.isEmpty,
          empty: _withGuide(
            canCreate,
            EmptyView(
              key: const ValueKey('courses-empty'),
              icon: AppIcons.graduationCap,
              message: canCreate ? l10n.coursesEmptyTeacher : (canJoin ? l10n.coursesEmptyStudent : l10n.coursesEmptyOther),
              // Both ways in as two large buttons (create is the main one); with data the head's "+" takes over.
              action: canCreate || canJoin
                  ? ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 320),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (canCreate)
                            SizedBox(
                              height: 52,
                              child: UButton(
                                key: const ValueKey('empty-create-course'),
                                onPressed: () => _create(context, ref),
                                icon: AppIcons.plus,
                                label: Text(l10n.courseCreateFirst),
                              ),
                            ),
                          if (canCreate && canJoin) const SizedBox(height: 12),
                          if (canJoin)
                            SizedBox(
                              height: 52,
                              child: canCreate
                                  ? UButton.secondary(
                                      key: const ValueKey('empty-join-course'),
                                      onPressed: () => context.go(Routes.joinCourse),
                                      icon: AppIcons.keyRound,
                                      label: Text(l10n.courseJoin),
                                    )
                                  : UButton(
                                      key: const ValueKey('empty-join-course'),
                                      onPressed: () => context.go(Routes.joinCourse),
                                      icon: AppIcons.keyRound,
                                      label: Text(l10n.courseJoin),
                                    ),
                            ),
                        ],
                      ),
                    )
                  : null,
            ),
          ),
          data: (list) => CourseRuledList(
            courses: list,
            header: canCreate ? OnboardingCard(courses: list) : null,
          ),
        ),
      ),
    );
  }
}

/// A teacher with no course yet also sees the first-course guide (SDD §22.44) under the empty state.
Widget _withGuide(bool teacher, Widget empty) => teacher
    ? Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          empty,
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: const OnboardingCard(courses: []),
          ),
        ],
      )
    : empty;

/// 週二 第3–4節 · 週四 第2節 (no times: the card is short), or null without meetings.
String? courseMeetingsLine(AppLocalizations l, List<CourseMeeting> meetings) {
  if (meetings.isEmpty) return null;
  return meetings.map((m) => '${l.weekdayFull(weekdayLabel(l, m.weekday))} ${meetingPeriods(l, m)}').join(' · ');
}

/// My courses as a ruled page: one course per line, hairlines between, in a centred column (about the width of
/// a handout) on wide windows.
class CourseRuledList extends StatelessWidget {
  const CourseRuledList({super.key = const ValueKey('course-cards'), required this.courses, this.archived = false, this.header});
  final List<CourseSummary> courses;

  /// Above the first course (the first-course guide, which takes no room once closed).
  final Widget? header;

  /// Archived list: greyed margin marks and the archive date instead of meeting times, grouped under a heading
  /// for each term (the server sends them newest term first, SDD §22.62).
  final bool archived;

  static const maxWidth = 880.0;

  @override
  Widget build(BuildContext context) {
    final compact = WindowSize.of(context) == WindowSize.compact;
    // A role tag on every line says nothing when they are all the same (a teacher's own courses).
    final showRole = courses.map((c) => c.role).toSet().length > 1;
    return LayoutBuilder(
      builder: (context, box) {
        final side = compact ? 0.0 : ((box.maxWidth - maxWidth) / 2).clamp(24.0, double.infinity);
        return ListView.builder(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(side, 8, side, 96),
          itemCount: courses.length,
          itemBuilder: (context, i) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (i == 0) ?header,
              if (archived && (i == 0 || _term(courses[i]) != _term(courses[i - 1]))) _TermHeading(term: _term(courses[i])),
              CourseRow(
                key: ValueKey(archived ? 'archived-${courses[i].id}' : 'course-card-${courses[i].id}'),
                course: courses[i],
                showRole: showRole,
              ),
              const RuleDivider(),
            ],
          ),
        );
      },
    );
  }

  static String? _term(CourseSummary c) => (c.semester?.isEmpty ?? true) ? null : c.semester;
}

/// The heading above one term's archived courses; null = courses with no term.
class _TermHeading extends StatelessWidget {
  const _TermHeading({required this.term});
  final String? term;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Padding(
      key: ValueKey('archived-term-${term ?? ''}'),
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 6),
      child: Semantics(
        header: true,
        child: Text(term ?? l10n.courseTermNone, style: theme.textTheme.titleSmall?.copyWith(color: context.appColors.inkSoft)),
      ),
    );
  }
}

/// One course on the ruled page: a short mark in the course's colour (same as its timetable blocks) in the
/// margin, then the title, the semester (and instructor for students and TAs) and the meeting times. Tags only
/// when they tell something apart: the role (when roles are mixed) and "hidden from students". Archived courses
/// go grey and show the archive date.
class CourseRow extends StatelessWidget {
  const CourseRow({super.key, required this.course, this.showRole = true});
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
        ? l10n.courseArchivedOn(dateText(l10n, DateTime.fromMillisecondsSinceEpoch(c.archivedAt!)))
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
    return UTappable(
      onTap: () => context.go(Routes.course(c.id)),
      builder: (context, s) {
        final active = s.contains(WidgetState.pressed) || s.contains(WidgetState.hovered) || s.contains(WidgetState.focused);
        return ColoredBox(
          color: active ? colors.accentSoft : Colors.transparent,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // The margin mark: as tall as the title's first line.
                Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: CourseSpine(color: archived ? colors.lineStrong : courseHue(c.id).spineOf(theme.brightness), width: 4, height: 18),
                ),
                const SizedBox(width: 12),
                Expanded(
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
                      const SizedBox(height: 6),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(top: 1),
                            child: Icon(footIcon, size: 14, color: colors.muted),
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
                      if (tags.isNotEmpty) ...[const SizedBox(height: 8), Wrap(spacing: 6, runSpacing: 6, children: tags)],
                    ],
                  ),
                ),
                // What is new (live hints and the server's counts): a count, and the parts for a screen reader. Not on archived courses.
                if (!archived)
                  Padding(
                    padding: const EdgeInsets.only(top: 2, left: 8),
                    child: CourseNewBadge(courseId: c.id),
                  ),
                Padding(
                  padding: const EdgeInsets.only(top: 4, left: 8),
                  child: Icon(AppIcons.chevronRight, size: 16, color: colors.muted),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
