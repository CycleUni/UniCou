import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/l10n/date_text.dart';
import '../../core/layout/breakpoints.dart';
import '../../core/routing/routes.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/paper/paper.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/async_view.dart';
import '../../shared/widgets/empty_view.dart';
import '../../shared/widgets/saved_copy.dart';
import '../../shared/widgets/skeleton.dart';
import '../attendance/attendance_labels.dart' show weekdayLabel;
import '../onboarding/onboarding_card.dart';
import '../timetable/course_colors.dart';
import 'course_form_dialog.dart';
import 'course_models.dart';
import 'course_new_badge.dart';
import 'courses_repository.dart';
import 'meetings_editor.dart' show meetingPeriods;
import 'shown_courses.dart';

String courseRoleLabel(AppLocalizations l10n, CourseRole r) => switch (r) {
  CourseRole.owner => l10n.courseRoleOwner,
  CourseRole.ta => l10n.courseRoleTa,
  CourseRole.student => l10n.courseRoleStudent,
};

/// S-CRS-02 / T-CRS-01: my courses as a spaced list, one course per group (D37).
class CourseListPage extends ConsumerStatefulWidget {
  const CourseListPage({super.key});

  @override
  ConsumerState<CourseListPage> createState() => _CourseListPageState();
}

class _CourseListPageState extends ConsumerState<CourseListPage> {
  GoRouterDelegate? _router;
  CoursesFreshness? _freshness;
  bool _onTop = true;
  bool _tickerEnabled = false;
  bool _visible = false;

  bool _computeOnTop() {
    final config = _router?.currentConfiguration;
    return config == null || config.isEmpty || config.isError || config.last.matchedLocation == Routes.courses;
  }

  void _updateVisibility() {
    final now = _tickerEnabled && _onTop;
    final becameVisible = now && !_visible;
    _visible = now;
    if (becameVisible) _scheduleCheck();
  }

  void _onRoute() {
    if (!mounted) return;
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _onRoute());
      return;
    }
    _onTop = _computeOnTop();
    _updateVisibility();
  }

  void _onFreshnessSignal() {
    if (mounted && _visible) _scheduleCheck();
  }

  void _scheduleCheck() {
    scheduleMicrotask(() {
      if (!mounted || !_visible) return;
      if (ref.read(coursesProvider).isLoading) return;
      if (ref.read(coursesFreshnessProvider).consumeStale()) {
        ref.invalidate(coursesProvider);
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_router == null) {
      _router = GoRouter.maybeOf(context)?.routerDelegate;
      _router?.addListener(_onRoute);
    }
    _tickerEnabled = TickerMode.valuesOf(context).enabled;
    _onTop = _computeOnTop();
    _updateVisibility();
  }

  @override
  void dispose() {
    _router?.removeListener(_onRoute);
    _freshness?.removeListener(_onFreshnessSignal);
    super.dispose();
  }

  Future<void> _pull() async {
    try {
      final done = ref.refresh(coursesProvider.future);
      await done;
    } on Object {
      // Shown by the page (the error view or the note above the copy).
    }
  }

  Future<void> _create(BuildContext context, WidgetRef ref) async {
    final created = await showCourseFormDialog(context);
    if (created == null || !context.mounted) return;
    ref.invalidate(coursesProvider);
    // New course: times and join code first (both skippable), then the course.
    context.go(Routes.courseSetup(created.id));
  }

  @override
  Widget build(BuildContext context) {
    final freshness = ref.watch(coursesFreshnessProvider);
    if (!identical(_freshness, freshness)) {
      _freshness?.removeListener(_onFreshnessSignal);
      _freshness = freshness;
      freshness.addListener(_onFreshnessSignal);
    }
    final l10n = AppLocalizations.of(context);
    final me = ref.watch(authStateProvider);
    final user = me is SignedIn ? me : null;
    final canCreate = user?.canCreateCourses ?? false;
    final canJoin = user?.canJoinCourses ?? false;
    final (value: courses, :savedAt, :offline) = ref.watch(shownCoursesProvider);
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
        // D34: the guide's "?" entry stays for every teacher, closed or not, however many courses exist.
        if (canCreate)
          UIconButton(
            key: const ValueKey('onboarding-show'),
            tooltip: l10n.onboardingShow,
            icon: AppIcons.circleQuestionMark,
            onPressed: () => ref.read(onboardingReopenedProvider.notifier).reopen(),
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
        onRefresh: _pull,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (offline && savedAt != null) SavedCopyNote(savedAt),
            Expanded(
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
                  header: canCreate ? OnboardingCard(courses: list, onCreateCourse: () => _create(context, ref)) : null,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A teacher with no course yet also sees the first-course guide (SDD §22.44) under the empty state.
/// Its first step has no button of its own there: creating a course is the empty state's.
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

/// Weekday and periods per meeting (no times: the card is short), or null without meetings.
String? courseMeetingsLine(AppLocalizations l, List<CourseMeeting> meetings) {
  if (meetings.isEmpty) return null;
  return meetings.map((m) => '${l.weekdayFull(weekdayLabel(l, m.weekday))} ${meetingPeriods(l, m)}').join(' · ');
}

/// My courses: a ruled list on phones (like the Manage hub), or rounded shadowless cards ([UObjectCard])
/// with a 12 px gap in a centred column (about the width of a handout) on wider windows.
class CourseRuledList extends ConsumerWidget {
  const CourseRuledList({super.key = const ValueKey('course-cards'), required this.courses, this.archived = false, this.header});
  final List<CourseSummary> courses;

  /// Above the first course (the first-course guide, which takes no room once closed).
  final Widget? header;

  /// Archived list: greyed margin marks and the archive date instead of meeting times, grouped under a heading
  /// for each term (the server sends them newest term first, SDD §22.62).
  final bool archived;

  static const maxWidth = 880.0;

  /// On a desktop window the cards stand beside each other, as many as fit at this width.
  static const _cardMinWidth = 420.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final compact = WindowSize.of(context) == WindowSize.compact;
    final large = WindowSize.of(context) == WindowSize.large;
    // A role tag on every line says nothing when they are all the same (a teacher's own courses).
    final mixed = courses.map((c) => c.role).toSet().length > 1;
    // Being a student goes unsaid, unless the account also teaches.
    final markStudent = mixed && ref.watch(marksStudentRoleProvider);
    return LayoutBuilder(
      builder: (context, box) {
        final side = switch (large) {
          true => AppSpacing.lg,
          false => compact ? 0.0 : ((box.maxWidth - maxWidth) / 2).clamp(24.0, double.infinity),
        };
        final perRow = large ? math.max(1, (box.maxWidth - side * 2 + AppSpacing.md) ~/ (_cardMinWidth + AppSpacing.md)) : 1;
        bool startsTerm(int i) => archived && (i == 0 || _term(courses[i]) != _term(courses[i - 1]));
        // Where each row starts: a term starts a new one.
        final starts = <int>[];
        for (var i = 0; i < courses.length; i++) {
          if (starts.isEmpty || startsTerm(i) || i - starts.last == perRow) starts.add(i);
        }
        Widget card(int i) => CourseRow(
          key: ValueKey(archived ? 'archived-${courses[i].id}' : 'course-card-${courses[i].id}'),
          course: courses[i],
          showRole: mixed && (courses[i].role.isStaff || markStudent),
        );
        return ListView.builder(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(side, AppSpacing.md, side, AppSpacing.md + MediaQuery.paddingOf(context).bottom),
          itemCount: starts.length,
          itemBuilder: (context, at) {
            final i = starts[at];
            final end = at + 1 < starts.length ? starts[at + 1] : courses.length;
            final newTerm = startsTerm(i);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // The ruled rows run to the screen edges on phones; the guide above them is a card and keeps its margin.
                if (i == 0 && header != null)
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: compact ? AppSpacing.lg : 0),
                    child: header,
                  ),
                if (newTerm) _TermHeading(term: _term(courses[i]), compact: compact),
                if (compact) ...[
                  if (i == 0 || newTerm) const RuleDivider(),
                  card(i),
                  const RuleDivider(),
                ] else ...[
                  if (perRow == 1)
                    card(i)
                  else
                    IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: AppSpacing.md,
                        children: [for (var k = i; k < i + perRow; k++) Expanded(child: k < end ? card(k) : const SizedBox.shrink())],
                      ),
                    ),
                  // Objects separate by the 12 px list rhythm; no ruled line between courses.
                  const SizedBox(height: AppSpacing.md),
                ],
              ],
            );
          },
        );
      },
    );
  }

  static String? _term(CourseSummary c) => (c.semester?.isEmpty ?? true) ? null : c.semester;
}

/// The heading above one term's archived courses; null = courses with no term (their rows show their own dates).
class _TermHeading extends StatelessWidget {
  const _TermHeading({required this.term, this.compact = false});
  final String? term;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final horizontal = compact ? AppSpacing.lg : AppSpacing.xs;
    return Padding(
      key: ValueKey('archived-term-${term ?? ''}'),
      padding: EdgeInsets.fromLTRB(horizontal, AppSpacing.xl, horizontal, AppSpacing.md),
      child: Semantics(
        header: true,
        child: Text(term ?? l10n.courseTermNone, style: theme.textTheme.titleSmall?.copyWith(color: context.appColors.inkSoft)),
      ),
    );
  }
}

/// One course row: on phones a ruled list entry (no card border or shadow); on wider windows a rounded
/// shadowless card ([UObjectCard]). Both keep the inset spine bar in the course's colour (same as its
/// timetable blocks), then the title, the semester (and instructor for students and TAs) and the meeting
/// times. Tags only when they tell something apart: the role (when roles are mixed; "student" only for
/// an account that also teaches) and "hidden from students". Archived courses go grey and show the archive date.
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
    final subtitle = [?c.dates.text(l10n), ?instructor].join(' · ');
    final tags = [
      if (showRole) PaperTag(courseRoleLabel(l10n, c.role), variant: archived ? PaperTagVariant.muted : PaperTagVariant.normal),
      if (!c.visibleToStudents) PaperTag(l10n.courseHiddenFromStudents, icon: AppIcons.eyeOff, variant: PaperTagVariant.muted),
    ];
    final hue = courseHue(c.id);
    final body = IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // The inset spine: a rounded bar clear of the row's ends, as tall as the content.
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: CourseSpine(color: archived ? colors.lineStrong : hue.spineOf(theme.brightness), width: 6, rounded: true),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  c.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleLarge?.copyWith(color: archived ? colors.muted : colors.ink),
                ),
                if (subtitle.isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    subtitle,
                    maxLines: c.dateMode == CourseDateMode.term ? 1 : 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium!.copyWith(color: archived ? colors.muted : colors.inkSoft),
                  ),
                ],
                const SizedBox(height: AppSpacing.sm),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: EdgeInsets.zero,
                      child: Icon(footIcon, size: 14, color: colors.muted),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Text(
                        footText,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium!.copyWith(color: footColor),
                      ),
                    ),
                  ],
                ),
                if (tags.isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.sm),
                  Wrap(spacing: AppSpacing.sm, runSpacing: AppSpacing.sm, children: tags),
                ],
              ],
            ),
          ),
          // What is new (live hints and the server's counts): a count, and the parts for a screen reader. Not on archived courses.
          if (!archived)
            Align(
              alignment: Alignment.topCenter,
              child: Padding(
                padding: const EdgeInsets.only(top: AppSpacing.xs, left: AppSpacing.sm),
                child: CourseNewBadge(courseId: c.id),
              ),
            ),
          Align(
            alignment: Alignment.topCenter,
            child: Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xs, left: AppSpacing.sm),
              child: Icon(AppIcons.chevronRight, size: 16, color: colors.muted),
            ),
          ),
        ],
      ),
    );
    if (WindowSize.of(context) == WindowSize.compact) {
      return UTappable(
        onTap: () => context.go(Routes.course(c.id)),
        focusRing: false,
        builder: (context, s) => UInsetGround(
          states: s,
          selectedFrame: false,
          focusStyle: UInsetFocusStyle.ground,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: context.ui.minTarget),
            child: Padding(padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.lg, AppSpacing.sm, AppSpacing.lg), child: body),
          ),
        ),
      );
    }
    return UObjectCard(
      shadow: false,
      onTap: () => context.go(Routes.course(c.id)),
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.lg, AppSpacing.md, AppSpacing.lg),
      child: body,
    );
  }
}
