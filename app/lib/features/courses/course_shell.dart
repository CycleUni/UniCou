import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/layout/adaptive_scaffold.dart';
import '../../core/layout/breakpoints.dart';
import '../../core/layout/section_strip.dart';
import '../../core/realtime/course_changed.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/realtime/live_socket.dart' show LiveStop;
import '../../core/routing/routes.dart';
import '../../core/storage/page_cache.dart' show mayRefreshOnReturn;
import '../../core/theme/app_icons.dart';
import '../../core/time/clock.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/async_view.dart';
import '../../shared/widgets/empty_view.dart';
import '../../shared/widgets/error_view.dart';
import '../../shared/widgets/saved_copy.dart';
import '../../shared/widgets/skeleton.dart';
import '../../shared/widgets/user_menu.dart';
import '../ai_changes/ai_change_pages.dart';
import '../ai_changes/ai_changes_notice.dart';
import '../ai_changes/ai_changes_repository.dart';
import '../announcements/announcements_repository.dart';
import '../exam/exam_list.dart' show examHandedIn;
import '../onboarding/sample_course.dart';
import '../roster/groups_page.dart' show MyGroupButton;
import '../roster/member_status.dart' show MyStudentNoBanner;
import '../stats/stats_tab.dart' show StatsTab;
import 'course_archive.dart';
import 'course_badges.dart';
import 'course_content_sync.dart';
import 'course_groups.dart';
import 'course_hub_page.dart' show hubBranchPaths, staffHubPaths;
import 'course_models.dart';
import 'courses_repository.dart';
import 'join_code_card.dart';
import 'meetings_editor.dart';
import 'shown_course.dart';

/// A course tab: one StatefulShellRoute branch each (SDD §16.4).
class CourseTab {
  const CourseTab(
    this.path,
    this.icon,
    this.label, {
    this.staffLabel,
    this.staffIcon,
    this.staffOnly = false,
    this.studentOnly = false,
    this.hubOnly = false,
  });
  final String path;
  final IconData icon;
  final String Function(AppLocalizations) label;

  /// The teaching staff's name for the tab where it holds more for them; null = [label].
  final String Function(AppLocalizations)? staffLabel;
  final IconData? staffIcon;

  /// Hidden from students; the backend refuses the data anyway (this is only navigation).
  final bool staffOnly;

  /// Only students' (their exams); staff build and run exams from Activities.
  final bool studentOnly;

  /// The directory branch: behind it are a student's records on a phone and, at every width, the staff's list of pages about
  /// their students.
  final bool hubOnly;
}

final courseTabs = [
  CourseTab('live', AppIcons.zap, (l) => l.tabLive, staffLabel: (l) => l.tabLiveStaff, staffIcon: AppIcons.monitorSmartphone),
  CourseTab('activities', AppIcons.fileQuestionMark, (l) => l.tabActivities, staffLabel: (l) => l.tabActivitiesStaff),
  CourseTab('attendance', AppIcons.userCheck, (l) => l.tabAttendance),
  CourseTab('assignments', AppIcons.clipboardList, (l) => l.tabAssignments),
  CourseTab('exams', AppIcons.fileCheck, (l) => l.examsTitle, studentOnly: true),
  CourseTab('announcements', AppIcons.megaphone, (l) => l.tabAnnouncements),
  CourseTab('discussions', AppIcons.messageSquareText, (l) => l.tabDiscussions),
  CourseTab('roster', AppIcons.users, (l) => l.hubRoster, staffOnly: true),
  // Students see their own statistics here (S-GRD-01).
  CourseTab('stats', AppIcons.chartColumn, (l) => l.tabStats, staffLabel: (l) => l.hubStats),
  // Staff: the course's settings; students: the course's details and leaving it.
  CourseTab('settings', AppIcons.settings, (l) => l.tabSettings),
  // Appended last so the other branch indexes stay put; the label depends on the role (see the shell).
  CourseTab('hub', AppIcons.layoutDashboard, (l) => l.tabHubStudent, hubOnly: true),
];

/// A student's tabs kept as their own slot on a phone; everything else sits behind the hub slot.
const _phonePrimary = ['live', 'attendance', 'assignments', 'exams', 'announcements', 'discussions'];

/// Alive while the course's frame is: back in the App, the open course is read again once it is old.
final _courseReturnProvider = Provider.autoDispose.family<void, String>((ref, cid) {
  final lifecycle = AppLifecycleListener(
    onResume: () {
      final auth = ref.read(authStateProvider);
      if (auth is! SignedIn || !mayRefreshOnReturn(auth)) return;
      if (ref.read(courseFreshnessProvider((auth.userId, cid))).takeReturn(ref.read(clockProvider)())) ref.invalidate(courseProvider(cid));
    },
  );
  ref.onDispose(lifecycle.dispose);
});

/// Course frame: title from the course, navigation by the course role: a student's tabs, or the staff's groups
/// ([courseGroups]) with a strip for the pages of the open one. D26: until the role is known
/// no tabs are shown (a skeleton holds their place), so the frame never flashes the staff tabs at a
/// student or the student tabs at staff before settling. A course opened before draws title and tabs from its saved copy.
class CourseShell extends ConsumerWidget {
  const CourseShell({super.key, required this.courseId, required this.shell, this.statsView});

  final String courseId;
  final StatefulNavigationShell shell;

  /// The view of the statistics the address names (`?view=grades`): it has an entry, and so a name, of its own.
  final String? statsView;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    // What the server said, for whatever acts; `drawn` may be the copy, for the frame alone.
    final course = ref.watch(courseProvider(courseId));
    final shown = ref.watch(shownCourseProvider(courseId));
    final drawn = shown.value.value;
    ref.watch(_courseReturnProvider(courseId));
    // Without an answer yet (no connection when the course was opened): a pull or another tab asks again.
    void askAgain() {
      final now = ref.read(courseProvider(courseId));
      if (now.hasError && !now.hasValue && !now.isLoading) ref.invalidate(courseProvider(courseId));
    }

    ref.listen(liveProvider(courseId).select((s) => s.stop), (_, stop) {
      if (stop == LiveStop.forbidden || stop == LiveStop.courseGone) forgetSavedCourse(ref.read, courseId);
    });
    // D35: removed from the course, or the course was deleted, while it was open: a full-page explanation
    // with a way back, never the stale course left on screen.
    final stop = ref.watch(liveProvider(courseId).select((s) => s.stop));
    if (stop == LiveStop.forbidden || stop == LiveStop.courseGone) {
      final gone = stop == LiveStop.courseGone;
      return UPage(
        leading: UBackButton(onPressed: () => context.go(Routes.courses)),
        body: EmptyView(
          key: ValueKey(gone ? 'course-gone' : 'course-forbidden'),
          icon: gone ? AppIcons.searchX : AppIcons.lock,
          kind: gone ? EmptyKind.notFound : EmptyKind.noPermission,
          message: gone ? l10n.courseRemovedTitle : l10n.courseForbiddenTitle,
          hint: gone ? l10n.courseRemovedHint : l10n.courseForbiddenHint,
          action: UButton(
            key: const ValueKey('course-gone-back'),
            onPressed: () => context.go(Routes.courses),
            label: Text(l10n.backToCourses),
          ),
        ),
      );
    }
    // A reload that finds the member gone (removed from the course while it was open, SDD 9.4.4) ends the same way as a first
    // load that is refused: the error with its back button, not a half-working course.
    final lost = course.error is AppError && ((course.error! as AppError).status == 403 || (course.error! as AppError).status == 404);
    if (course.hasError && (drawn == null || lost)) {
      return UPage(
        leading: UBackButton(onPressed: () => context.go(Routes.courses)),
        body: ErrorView(error: course.error!, describe: ErrorCodeMapper.describe, onRetry: () => ref.invalidate(courseProvider(courseId))),
      );
    }
    final role = drawn?.role;
    // `course.changed roster`: a student hears it only for their own standing (removed, audit flag): the course is read once,
    // which also tells a removed one. Staff hear every roster write and read the course only while it is still empty (the
    // "invite students" banner); no listener otherwise, so a busy roster costs the shell nothing.
    if (course.value?.role == CourseRole.student || course.value?.studentCount == 0) {
      listenCourseChanged(
        ref,
        courseId,
        'roster',
        () => ref.invalidate(courseProvider(courseId)),
        active: () => ref.context.mounted,
        ledger: ref.watch(hintLedgerProvider((courseId, 'course'))),
      );
    }
    // The owner archived the course while it was open (`course.archived`, then close 4010): reload it so
    // the read-only banner shows. `course.deleted` is unchanged.
    ref.listen(courseArchivedLiveProvider, (_, e) {
      if (e?.courseId == courseId) invalidateCourseArchive(ref.invalidate, courseId);
    });
    final archived = drawn?.isArchived ?? false;
    // S-FBK-01: unread badge on the announcements tab.
    final unread = ref.watch(announcementUnreadProvider(courseId));
    // Counts on Assignments (to hand in), Exams (running now) and Discussions (new posts by others).
    final badges = ref.watch(courseBadgesProvider(courseId));
    final openExams = ref.watch(
      liveProvider(courseId)
          .select((s) => s.activities.values.where((a) => a.isExam && a.isOpen && !(role == CourseRole.student && examHandedIn(a))).length),
    );
    // Renewal is refused on an archived course, so there is nothing to remind about there.
    final invitesExpiring = archived ? null : badges?.invitesExpiring;
    int? countOf(String path) => switch (path) {
      'announcements' => unread,
      'assignments' => badges?.assignments,
      'exams' => openExams,
      'discussions' => badges?.discussions,
      // The roster sits inside the hub, whose entry carries the count.
      'hub' => invitesExpiring,
      _ => null,
    };
    final isStudent = role == CourseRole.student;
    // Attendance may be hidden from Home (show_on_home): inside the course a student must still notice it.
    final checkInDue = isStudent && ref.watch(liveProvider(courseId).select((s) => s.pendingCheckIn != null));
    final classRunning =
        !isStudent &&
        ref.watch(
          liveProvider(courseId)
              .select((s) => s.attendance.values.any((a) => a.isOpen) || s.activities.values.any((a) => a.isOpen && !a.isExam)),
        );
    final compact = WindowSize.of(context).isCompact;
    final hubIndex = courseTabs.indexWhere((t) => t.hubOnly);
    // Students, phone: six primary tabs plus the hub; wider: every tab of theirs (the hub stays hidden).
    // D26: role unknown = no destinations at all; the skeleton strip in the body holds the tab bar's place.
    final visible = !isStudent
        ? const <int>[]
        : compact
        ? [for (final p in _phonePrimary) courseTabs.indexWhere((t) => t.path == p), hubIndex]
        : [
            for (var i = 0; i < courseTabs.length; i++)
              if (!courseTabs[i].hubOnly && !courseTabs[i].staffOnly) i,
          ];
    final groups = role == null || isStudent ? const <CourseGroup>[] : courseGroups;
    final current = shell.currentIndex;
    final tab = courseTabs[current].path;
    // Badges follow the content the socket pushes; the tab on screen shows it itself.
    ref.watch(courseContentSyncProvider(courseId)).visiblePath = tab;
    // Reached through the hub (a student's on a phone, the staff's at every width): it carries its own name there, and back
    // leads to the hub.
    final behindHub =
        !courseTabs[current].hubOnly && (groups.isEmpty ? compact && hubBranchPaths.contains(tab) : staffHubPaths.contains(tab));
    var selected = groups.isEmpty ? visible.indexOf(current) : courseGroupOf(tab);
    if (selected < 0 && behindHub) selected = visible.length - 1;
    final strip = groups.isEmpty ? const <String>[] : groups[selected].strip;
    void toHub() => context.go('${Routes.courses}/$courseId/hub');
    String labelOf(CourseTab t) =>
        t.hubOnly ? (isStudent ? l10n.tabHubStudent : l10n.groupStudents) : (isStudent ? t.label : t.staffLabel ?? t.label)(l10n);
    CourseTab tabAt(String path) => courseTabs.firstWhere((t) => t.path == path);
    // Not goBranch: the branch remembers where it last was, which can be another course's page.
    void open(String path) {
      context.go('${Routes.courses}/$courseId/$path');
      askAgain();
      unawaited(ref.read(courseBadgesProvider(courseId).notifier).refreshIfStale());
    }

    final blocked = isStudent && courseTabs[current].staffOnly;
    final frame = AdaptiveScaffold(
      documentTitle: drawn?.title,
      leading: UBackButton(key: const ValueKey('back-to-courses'), onPressed: behindHub ? toHub : () => context.go(Routes.courses)),
      // D26: the title carries the viewer's role in this course (teacher / TA), so the frame says which side of
      // the course this is without opening a tab. A student is marked only when the account also teaches
      // ([marksStudentRoleProvider]). Behind the hub it is the page's name alone.
      title: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              role != null && behindHub
                  ? (tab == 'stats' && !isStudent && statsView == StatsTab.gradesView ? l10n.gradeTab : labelOf(courseTabs[current]))
                  : drawn?.title ?? '',
              key: const ValueKey('course-title'),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (role != null && !behindHub && (role.isStaff || ref.watch(marksStudentRoleProvider))) ...[
            const SizedBox(width: 8),
            // Role badge is chrome, not content: never selectable, never I-beam.
            SelectionContainer.disabled(
              child: Container(
                key: const ValueKey('course-role-badge'),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(switch (role) {
                  CourseRole.owner => l10n.roleTeacher,
                  CourseRole.ta => l10n.roleTa,
                  CourseRole.student => l10n.roleStudent,
                }, style: Theme.of(context).textTheme.labelSmall),
              ),
            ),
          ],
        ],
      ),
      actions: [
        if (role != null && role.isStaff && !archived) InviteStudentsButton(courseId: courseId, enabled: course.hasValue),
        MeetingTimesButton(courseId: courseId),
        if (isStudent) MyGroupButton(courseId: courseId),
      ],
      userMenu: const UserMenuButton(),
      // Phones: the course's tabs are its contents, under the title; the bottom bar is not swapped out.
      contentsOnCompact: true,
      selectedIndex: selected < 0 ? 0 : selected,
      // Tapping the already open slot, or the hub slot, returns to that branch's first page.
      onDestinationSelected: (i) => open(groups.isEmpty ? courseTabs[visible[i]].path : groups[i].opens),
      destinations: [
        for (final (i, g) in groups.indexed)
          AdaptiveDestination(
            icon: g.icon,
            label: g.label(l10n),
            wraps: true,
            badge: {g.opens, ...g.strip}.fold<int>(0, (n, path) => n + (countOf(path) ?? 0)),
            // Something the class is answering right now, seen from another group.
            dot: g.opens == 'live' && i != selected && classRunning,
          ),
        for (final i in visible)
          AdaptiveDestination(
            // The hub holds a student's own record but the staff's tools: different icons for different pages.
            icon: courseTabs[i].hubOnly && isStudent ? AppIcons.trendingUp : courseTabs[i].icon,
            label: labelOf(courseTabs[i]),
            badge: countOf(courseTabs[i].path),
            dot: courseTabs[i].path == 'attendance' && checkInDue,
          ),
      ],
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // D26: skeleton where the tab bar will be, until the role decides which tabs exist.
          if (role == null)
            const Padding(
              key: ValueKey('course-tabs-skeleton'),
              padding: EdgeInsets.fromLTRB(16, 14, 16, 14),
              child: Row(
                children: [
                  SkeletonBox(width: 56, height: 14),
                  SizedBox(width: 20),
                  SkeletonBox(width: 56, height: 14),
                  SizedBox(width: 20),
                  SkeletonBox(width: 56, height: 14),
                  SizedBox(width: 20),
                  SkeletonBox(width: 56, height: 14),
                ],
              ),
            ),
          if (strip.isNotEmpty)
            SectionStrip(
              label: groups[selected].label(l10n),
              destinations: [
                for (final p in strip)
                  AdaptiveDestination(icon: tabAt(p).staffIcon ?? tabAt(p).icon, label: labelOf(tabAt(p)), badge: countOf(p)),
              ],
              selectedIndex: strip.contains(tab) ? strip.indexOf(tab) : null,
              onSelected: (i) => open(strip[i]),
            ),
          if (shown.savedAt case final at? when shown.offline) SavedCopyNote(at),
          if (archived) ArchivedCourseBanner(course: drawn!, enabled: course.hasValue),
          // A sample course has no join code to share; its banner says what it is and removes it (SDD §22.44).
          if (!archived && drawn != null && drawn.isSample && drawn.isPrimary) SampleCourseBanner(course: drawn, enabled: course.hasValue),
          // Not from the copy, which has no join code: the banner would say that it is off.
          if (!archived && course.value?.studentCount == 0 && !course.value!.isSample) EmptyCourseBanner(course: course.value!),
          // D8: a student whose number is claimed/conflicting sees it on every tab, not only staff on Roster.
          if (isStudent) MyStudentNoBanner(studentNo: course.value?.myStudentNo, state: course.value?.myStudentNoState),
          Expanded(
            // What an AI tool changed on this tab. One request for the whole course, made here once the role is known.
            child: AiChangesNotice(
              courseId: courseId,
              pages: course.value == null ? const {} : aiPagesOfCourseTab(tab, staff: course.value!.role.isStaff),
              // D22: a staff-only page for a student is no-permission, never a create empty state.
              child: blocked
                  // For the server to say: the copy may be from before this student became a TA.
                  ? AsyncView<CourseDetail>(
                      value: course,
                      loading: const SkeletonList(),
                      onRetry: () => ref.invalidate(courseProvider(courseId)),
                      describeError: ErrorCodeMapper.describe,
                      data: (_) => EmptyView(
                        icon: AppIcons.lock,
                        kind: EmptyKind.noPermission,
                        message: l10n.staffOnly,
                        hint: l10n.emptyNoPermissionHint,
                      ),
                    )
                  : URefreshAlso(
                      onRefresh: () {
                        askAgain();
                        unawaited(ref.read(aiChangesProvider(courseId).notifier).refresh());
                      },
                      child: shell,
                    ),
            ),
          ),
        ],
      ),
    );
    // The system back takes the same way as the button.
    return PopScope(
      canPop: !behindHub,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) toHub();
      },
      child: frame,
    );
  }
}
