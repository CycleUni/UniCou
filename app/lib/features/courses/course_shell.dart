import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/layout/adaptive_scaffold.dart';
import '../../core/layout/breakpoints.dart';
import '../../core/realtime/course_changed.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/realtime/live_socket.dart' show LiveStop;
import '../../core/realtime/live_state.dart';
import '../../core/routing/routes.dart';
import '../../core/theme/app_icons.dart';
import '../../core/theme/class_time.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/paper/paper.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/empty_view.dart';
import '../../shared/widgets/error_view.dart';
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
import 'course_archive.dart';
import 'course_badges.dart';
import 'course_content_sync.dart';
import 'course_hub_page.dart' show hubBranchPaths;
import 'course_models.dart';
import 'courses_repository.dart';
import 'join_code_card.dart';
import 'meetings_editor.dart';

/// A course tab: one StatefulShellRoute branch each (SDD §16.4).
class CourseTab {
  const CourseTab(
    this.path,
    this.icon,
    this.label, {
    this.staffLabel,
    this.staffOnly = false,
    this.studentOnly = false,
    this.hubOnly = false,
  });
  final String path;
  final IconData icon;
  final String Function(AppLocalizations) label;

  /// The teaching staff's name for the tab where it holds more for them; null = [label].
  final String Function(AppLocalizations)? staffLabel;

  /// Hidden from students; the backend refuses the data anyway (this is only navigation).
  final bool staffOnly;

  /// Only students' (their exams); staff build and run exams from Activities.
  final bool studentOnly;

  /// The phone-only directory branch: never listed on tablet/desktop.
  final bool hubOnly;
}

final courseTabs = [
  CourseTab('live', AppIcons.zap, (l) => l.tabLive),
  CourseTab('activities', AppIcons.fileQuestionMark, (l) => l.tabActivities, staffLabel: (l) => l.tabActivitiesStaff),
  CourseTab('attendance', AppIcons.userCheck, (l) => l.tabAttendance),
  CourseTab('assignments', AppIcons.clipboardList, (l) => l.tabAssignments),
  CourseTab('exams', AppIcons.fileCheck, (l) => l.examsTitle, studentOnly: true),
  CourseTab('announcements', AppIcons.megaphone, (l) => l.tabAnnouncements),
  CourseTab('discussions', AppIcons.messageSquareText, (l) => l.tabDiscussions),
  CourseTab('roster', AppIcons.users, (l) => l.tabRoster, staffOnly: true),
  // Students see their own statistics here (S-GRD-01).
  CourseTab('stats', AppIcons.chartColumn, (l) => l.tabStats),
  // Staff: the course's settings; students: the course's details and leaving it.
  CourseTab('settings', AppIcons.settings, (l) => l.tabSettings),
  // Appended last so the other branch indexes stay put; the label depends on the role (see the shell).
  CourseTab('hub', AppIcons.layoutDashboard, (l) => l.tabHubStudent, hubOnly: true),
];

/// Tabs kept as their own slot in the phone bottom bar; everything else sits behind the hub slot.
const _phonePrimary = ['live', 'attendance', 'assignments', 'exams', 'announcements', 'discussions'];

/// Course frame: title from the course, tabs filtered by the course role. D26: until the role is known
/// no tabs are shown (a skeleton holds their place), so the frame never flashes the staff tabs at a
/// student or the student tabs at staff before settling.
class CourseShell extends ConsumerWidget {
  const CourseShell({super.key, required this.courseId, required this.shell});

  final String courseId;
  final StatefulNavigationShell shell;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final course = ref.watch(courseProvider(courseId));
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
    if (course.hasError && (!course.hasValue || lost)) {
      return UPage(
        leading: UBackButton(onPressed: () => context.go(Routes.courses)),
        body: ErrorView(error: course.error!, describe: ErrorCodeMapper.describe, onRetry: () => ref.invalidate(courseProvider(courseId))),
      );
    }
    final role = course.value?.role;
    // `course.changed roster`: a student hears it only for their own standing (removed, audit flag): the course is read once,
    // which also tells a removed one. Staff hear every roster write and read the course only while it is still empty (the
    // "invite students" banner); no listener otherwise, so a busy roster costs the shell nothing.
    if (role == CourseRole.student || course.value?.studentCount == 0) {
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
    final archived = course.value?.isArchived ?? false;
    // S-FBK-01: unread badge on the announcements tab.
    final unread = ref.watch(announcementUnreadProvider(courseId));
    // Counts on Assignments (to hand in), Exams (running now) and Discussions (new posts by others).
    final badges = ref.watch(courseBadgesProvider(courseId));
    final openExams = ref.watch(
      liveProvider(courseId)
          .select((s) => s.activities.values.where((a) => a.isExam && a.isOpen && !(role == CourseRole.student && examHandedIn(a))).length),
    );
    // Renewal is refused on an archived course, so there is nothing to remind about there.
    final invitesExpiring = course.value?.isArchived ?? false ? null : badges?.invitesExpiring;
    int? countOf(String path) => switch (path) {
      'announcements' => unread,
      'assignments' => badges?.assignments,
      'exams' => openExams,
      'discussions' => badges?.discussions,
      // On phones Roster sits inside the hub, so its slot carries the count.
      'roster' || 'hub' => invitesExpiring,
      _ => null,
    };
    final isStudent = role == CourseRole.student;
    // Attendance may be hidden from Home (show_on_home): inside the course a student must still notice it.
    final checkInDue = isStudent && ref.watch(liveProvider(courseId).select((s) => s.pendingCheckIn != null));
    final compact = WindowSize.of(context).isCompact;
    final hubIndex = courseTabs.indexWhere((t) => t.hubOnly);
    // Phone: five primary tabs plus the role-named hub; wider: every tab (the hub stays hidden).
    // D26: role unknown = no destinations at all; the skeleton strip in the body holds the tab bar's place.
    final visible = role == null
        ? const <int>[]
        : compact
        ? [
            for (final p in _phonePrimary)
              if (isStudent || !courseTabs.firstWhere((t) => t.path == p).studentOnly) courseTabs.indexWhere((t) => t.path == p),
            hubIndex,
          ]
        : [
            for (var i = 0; i < courseTabs.length; i++)
              if (!courseTabs[i].hubOnly && !(isStudent && courseTabs[i].staffOnly) && !(!isStudent && courseTabs[i].studentOnly)) i,
          ];
    final current = shell.currentIndex;
    // Badges follow the content the socket pushes; the tab on screen shows it itself.
    ref.watch(courseContentSyncProvider(courseId)).visiblePath = courseTabs[current].path;
    var selected = visible.indexOf(current);
    // A phone reaches this tab through the hub: it carries its own name there, and back leads to the hub.
    final behindHub = compact && !courseTabs[current].hubOnly && hubBranchPaths.contains(courseTabs[current].path);
    if (selected < 0 && behindHub) selected = visible.length - 1;
    void toHub() => context.go('${Routes.courses}/$courseId/hub');
    String labelOf(CourseTab t) =>
        t.hubOnly ? (isStudent ? l10n.tabHubStudent : l10n.tabHubStaff) : (isStudent ? t.label : t.staffLabel ?? t.label)(l10n);
    final blocked = isStudent && courseTabs[current].staffOnly;
    // What the class does together (a question being asked, a sheet to sign) takes the student's whole screen: one page
    // without the course's frame, and one way back to it.
    final tab = courseTabs[current].path;
    final together =
        isStudent &&
        ref.watch(
          liveProvider(courseId).select(
            (s) => switch (tab) {
              'live' => _askingTheClass(s),
              'attendance' => s.openOrSettlingAttendance != null,
              _ => false,
            },
          ),
        );
    final asked = isStudent && tab != 'live' && ref.watch(liveProvider(courseId).select(_unansweredQuestion));
    void leaveClass() => context.go('${Routes.courses}/$courseId/${compact ? 'hub' : 'activities'}');
    final frame = AdaptiveScaffold(
      documentTitle: course.value?.title,
      leading: UBackButton(key: const ValueKey('back-to-courses'), onPressed: behindHub ? toHub : () => context.go(Routes.courses)),
      // D26: the title carries the viewer's role in this course (teacher / TA / student), so the frame says
      // which side of the course this is without opening a tab. Behind the hub it is the page's name alone.
      title: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              role != null && behindHub ? labelOf(courseTabs[current]) : course.value?.title ?? '',
              key: const ValueKey('course-title'),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (role != null && !behindHub) ...[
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
        if (role != null && role.isStaff && !archived) InviteStudentsButton(courseId: courseId),
        MeetingTimesButton(courseId: courseId),
        if (isStudent) MyGroupButton(courseId: courseId),
      ],
      userMenu: const UserMenuButton(),
      // Phones: the course's tabs are its contents, under the title; the bottom bar is not swapped out.
      contentsOnCompact: true,
      selectedIndex: selected < 0 ? 0 : selected,
      // Tapping the already open slot, or the hub slot, returns to that branch's first page.
      onDestinationSelected: (i) {
        // Not goBranch: the branch remembers where it last was, which can be another course's page.
        context.go('${Routes.courses}/$courseId/${courseTabs[visible[i]].path}');
        unawaited(ref.read(courseBadgesProvider(courseId).notifier).refreshIfStale());
      },
      destinations: [
        for (final i in visible)
          AdaptiveDestination(
            // The hub holds a student's own record but the staff's tools: different icons for different pages.
            icon: courseTabs[i].hubOnly && isStudent ? AppIcons.trendingUp : courseTabs[i].icon,
            label: labelOf(courseTabs[i]),
            badge: countOf(courseTabs[i].path),
            dot: courseTabs[i].path == 'attendance' ? checkInDue : courseTabs[i].path == 'live' && asked,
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
          if (archived) ArchivedCourseBanner(course: course.value!),
          // A sample course has no join code to share; its banner says what it is and removes it (SDD §22.44).
          if (!archived && course.value?.isSample == true && course.value!.isPrimary) SampleCourseBanner(course: course.value!),
          if (!archived && course.value?.studentCount == 0 && !course.value!.isSample) EmptyCourseBanner(course: course.value!),
          // D8: a student whose number is claimed/conflicting sees it on every tab, not only staff on Roster.
          if (isStudent) MyStudentNoBanner(studentNo: course.value?.myStudentNo, state: course.value?.myStudentNoState),
          Expanded(
            // What an AI tool changed on this tab. One request for the whole course, made here once the role is known.
            child: AiChangesNotice(
              courseId: courseId,
              pages: role == null ? const {} : aiPagesOfCourseTab(courseTabs[current].path, staff: role.isStaff),
              // D22: a staff-only page for a student is no-permission, never a create empty state.
              child: blocked
                  ? EmptyView(icon: AppIcons.lock, kind: EmptyKind.noPermission, message: l10n.staffOnly, hint: l10n.emptyNoPermissionHint)
                  : URefreshAlso(onRefresh: () => unawaited(ref.read(aiChangesProvider(courseId).notifier).refresh()), child: shell),
            ),
          ),
        ],
      ),
    );
    // The system back takes the same way as the button.
    return PopScope(
      canPop: !behindHub && !together,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        together ? leaveClass() : toHub();
      },
      child: ClassTime(
        on: together,
        child: together
            // The shell moves over with its pages' state: it has a key of its own.
            ? UPage(
                documentTitle: course.value?.title,
                body: ClassFocus(name: course.value?.title ?? '', onBack: leaveClass, child: shell),
              )
            : frame,
      ),
    );
  }
}

/// A question the class is on, or was on a moment ago. A peer review and a paper behind Safe Exam Browser are done alone.
bool _askingTheClass(LiveState s) {
  final asked = [...s.activities.values, ...s.settled.values].where((a) => !a.isExam);
  final now = asked.where((a) => a.isOpen);
  bool ours(LiveActivity a) => a.kind != 'peer' && !a.sebLocked;
  return now.isEmpty ? asked.any(ours) : ours(now.first);
}

bool _unansweredQuestion(LiveState s) =>
    s.activities.values.any((a) => !a.isExam && a.kind != 'peer' && a.isOpen && a.mine.isEmpty && a.submissionRev == 0);
