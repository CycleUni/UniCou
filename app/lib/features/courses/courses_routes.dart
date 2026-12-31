import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/layout/selection_gate.dart';
import '../../core/routing/keyed_route.dart';
import '../../core/routing/placeholder_page.dart';
import '../../core/routing/routes.dart';
import '../../l10n/gen/app_localizations.dart';
import '../activities/activities_routes.dart';
import '../activities/activities_tab.dart';
import '../announcements/announcements_routes.dart';
import '../announcements/announcements_tab.dart';
import '../assignments/assignments_routes.dart';
import '../assignments/assignments_tab.dart';
import '../attendance/attendance_routes.dart';
import '../attendance/attendance_tab.dart';
import '../courses/archived_courses_page.dart';
import '../courses/course_hub_page.dart';
import '../courses/course_list_page.dart';
import '../courses/course_settings_page.dart';
import '../courses/course_setup_page.dart';
import '../courses/course_shell.dart';
import '../courses/hub_routes.dart';
import '../courses/join_course_page.dart';
import '../deleted/deleted_routes.dart';
import '../discussions/discussions_routes.dart';
import '../discussions/discussions_tab.dart';
import '../exam/exam_list.dart';
import '../exam/exam_page.dart';
import '../live/live_routes.dart';
import '../live/live_tab.dart';
import '../roster/roster_page.dart';
import '../roster/roster_routes.dart';
import '../stats/stats_routes.dart';
import '../stats/stats_tab.dart';

/// The courses branch of the top-level shell: the list, join / archived, and one course (`:cid`) with its setup, its exam page
/// and the course frame whose tabs each bring their own sub-pages from their feature's `*_routes.dart`.
StatefulShellBranch coursesBranch(GlobalKey<NavigatorState> rootNavigatorKey) => StatefulShellBranch(
  routes: [
    GoRoute(
      path: Routes.courses,
      // Under every course page: read once the list itself is on screen.
      builder: (_, state) => BuiltOnTop(location: state.matchedLocation, builder: (_) => const CourseListPage()),
      routes: [
        GoRoute(
          path: 'join',
          builder: (_, state) => JoinCoursePage(initialCode: state.uri.queryParameters['code']),
        ),
        // Before :cid so `archived` is never read as a course id.
        GoRoute(path: 'archived', builder: (_, _) => const ArchivedCoursesPage()),
        // :cid lives on the parent so each branch's default route is parameter-free (go_router rule).
        GoRoute(
          path: ':cid',
          redirect: (_, state) => state.uri.pathSegments.length == 2 ? '${state.uri.path}/${courseTabs.first.path}' : null,
          routes: [
            // Right after creating a course (times and join code); full screen, no tabs.
            KeyedRoute(
              path: 'setup',
              parentNavigatorKey: rootNavigatorKey,
              builder: (_, state) => CourseSetupPage(courseId: state.pathParameters['cid']!),
            ),
            // An exam on its own page, full screen without the course frame (Safe Exam Browser and Take a
            // Test start here too, docs/05-seb-api.md §7).
            KeyedRoute(
              path: 'exam/:aid',
              parentNavigatorKey: rootNavigatorKey,
              builder: (_, state) => ExamPage(
                key: ValueKey('exam-${state.pathParameters['aid']}'),
                courseId: state.pathParameters['cid']!,
                activityId: state.pathParameters['aid']!,
                backTab: state.uri.queryParameters['from'] == 'exams' ? 'exams' : 'live',
              ),
            ),
            // Course pages open full screen above the top-level shell (their own navigation, back button);
            // the course list stays underneath, so popping returns to it.
            StatefulShellRoute(
              navigatorContainerBuilder: selectionGatedBranches,
              parentNavigatorKey: rootNavigatorKey,
              builder: (context, state, shell) =>
                  CourseShell(courseId: state.pathParameters['cid']!, shell: shell, statsView: state.uri.queryParameters['view']),
              branches: [
                for (final t in courseTabs)
                  StatefulShellBranch(
                    routes: [
                      KeyedRoute(
                        path: t.path,
                        builder: (context, state) => _coursePage(context, t, state),
                        // Every page below a tab opens full screen above the course frame: one app bar, one back
                        // button (a page inside the frame showed the course bar and its own on phones).
                        routes: [...?_tabRoutes[t.path]?.call(rootNavigatorKey)],
                      ),
                    ],
                  ),
              ],
            ),
          ],
        ),
      ],
    ),
  ],
);

/// Sub-pages of each course tab (they open full screen above the course frame).
final _tabRoutes = <String, List<RouteBase> Function(GlobalKey<NavigatorState>)>{
  'roster': rosterRoutes,
  'activities': activityRoutes,
  'live': liveRoutes,
  'hub': hubRoutes,
  'stats': statsRoutes,
  'assignments': assignmentRoutes,
  'announcements': announcementRoutes,
  'discussions': discussionRoutes,
  'attendance': attendanceRoutes,
  'settings': deletedRoutes,
};

Widget _coursePage(BuildContext context, CourseTab tab, GoRouterState state) {
  final cid = state.pathParameters['cid']!;
  return switch (tab.path) {
    'settings' => CourseSettingsPage(courseId: cid),
    'roster' => RosterPage(courseId: cid),
    'attendance' => AttendanceTab(courseId: cid),
    'assignments' => AssignmentsTab(courseId: cid),
    'live' => LiveTab(courseId: cid),
    'activities' => ActivitiesTab(courseId: cid),
    'exams' => ExamsTab(courseId: cid),
    'stats' => StatsTab(courseId: cid, view: state.uri.queryParameters['view']),
    'announcements' => AnnouncementsTab(courseId: cid),
    'discussions' => DiscussionsTab(courseId: cid),
    'hub' => CourseHubPage(courseId: cid),
    _ => PlaceholderPage(tab.label(AppLocalizations.of(context))),
  };
}
