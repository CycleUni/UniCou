import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/layout/adaptive_scaffold.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/routing/routes.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/widgets/empty_view.dart';
import '../../shared/widgets/error_view.dart';
import '../announcements/announcements_repository.dart';
import '../roster/groups_page.dart' show MyGroupButton;
import 'course_archive.dart';
import 'course_models.dart';
import 'courses_repository.dart';
import 'meetings_editor.dart';

/// A course tab: one StatefulShellRoute branch each (SDD §16.4).
class CourseTab {
  const CourseTab(this.path, this.icon, this.label, {this.staffOnly = false});
  final String path;
  final IconData icon;
  final String Function(AppLocalizations) label;

  /// Hidden from students; the backend refuses the data anyway (this is only navigation).
  final bool staffOnly;
}

final courseTabs = [
  CourseTab('live', Icons.bolt_outlined, (l) => l.tabLive),
  CourseTab('activities', Icons.quiz_outlined, (l) => l.tabActivities),
  CourseTab('attendance', Icons.how_to_reg_outlined, (l) => l.tabAttendance),
  CourseTab('assignments', Icons.assignment_outlined, (l) => l.tabAssignments),
  CourseTab('announcements', Icons.campaign_outlined, (l) => l.tabAnnouncements),
  CourseTab('roster', Icons.people_outline, (l) => l.tabRoster, staffOnly: true),
  // Students see their own statistics here (S-GRD-01).
  CourseTab('stats', Icons.bar_chart_outlined, (l) => l.tabStats),
  CourseTab('settings', Icons.settings_outlined, (l) => l.tabSettings, staffOnly: true),
];

/// Course frame: title from the course, tabs filtered by the course role. Until the role is known the
/// staff tabs stay visible (most course pages are opened by their staff); a student never sees them
/// once the course has loaded.
class CourseShell extends ConsumerWidget {
  const CourseShell({super.key, required this.courseId, required this.shell});

  final String courseId;
  final StatefulNavigationShell shell;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final course = ref.watch(courseProvider(courseId));
    if (course.hasError && !course.hasValue) {
      return Scaffold(
        appBar: AppBar(leading: BackButton(onPressed: () => context.go(Routes.courses))),
        body: ErrorView(error: course.error!, describe: ErrorCodeMapper.describe, onRetry: () => ref.invalidate(courseProvider(courseId))),
      );
    }
    final role = course.value?.role;
    // The owner archived the course while it was open (`course.archived`, then close 4010): reload it so
    // the read-only banner shows. `course.deleted` is unchanged.
    ref.listen(courseArchivedLiveProvider, (_, e) {
      if (e?.courseId == courseId) invalidateCourseArchive(ref, courseId);
    });
    final archived = course.value?.isArchived ?? false;
    // S-FBK-01: unread badge on the announcements tab.
    final unread = ref.watch(announcementUnreadProvider(courseId));
    final isStudent = role == CourseRole.student;
    // Attendance may be hidden from Home (show_on_home): inside the course a student must still notice it.
    final checkInDue = isStudent && ref.watch(liveProvider(courseId).select((s) => s.pendingCheckIn != null));
    final visible = [
      for (var i = 0; i < courseTabs.length; i++)
        if (!(isStudent && courseTabs[i].staffOnly)) i,
    ];
    final current = shell.currentIndex;
    final selected = visible.indexOf(current);
    final blocked = isStudent && courseTabs[current].staffOnly;
    return AdaptiveScaffold(
      leading: BackButton(key: const ValueKey('back-to-courses'), onPressed: () => context.go(Routes.courses)),
      title: Text(course.value?.title ?? '', key: const ValueKey('course-title')),
      actions: [
        MeetingTimesButton(courseId: courseId),
        if (isStudent) MyGroupButton(courseId: courseId),
        if (isStudent && course.value != null) LeaveCourseMenu(course: course.value!),
      ],
      selectedIndex: selected < 0 ? 0 : selected,
      onDestinationSelected: (i) => shell.goBranch(visible[i], initialLocation: visible[i] == current),
      destinations: [
        for (final i in visible)
          AdaptiveDestination(
            icon: courseTabs[i].icon,
            label: courseTabs[i].label(l10n),
            badge: courseTabs[i].path == 'announcements' ? unread : null,
            dot: courseTabs[i].path == 'attendance' && checkInDue,
          ),
      ],
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (archived) ArchivedCourseBanner(course: course.value!),
          Expanded(
            child: blocked ? EmptyView(icon: Icons.lock_outline, message: l10n.staffOnly) : shell,
          ),
        ],
      ),
    );
  }
}
