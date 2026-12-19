import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../features/activities/activities_tab.dart';
import '../../features/activities/question_bank_page.dart';
import '../../features/activities/question_import_page.dart';
import '../../features/alerts/alerts_page.dart';
import '../../features/alerts/early_warning_page.dart';
import '../../features/announcements/announcement_detail.dart';
import '../../features/announcements/announcement_editor_page.dart';
import '../../features/announcements/announcements_tab.dart';
import '../../features/assignments/assignment_editor_page.dart';
import '../../features/assignments/assignments_tab.dart';
import '../../features/assignments/feedback_first_page.dart';
import '../../features/attendance/attendance_code_page.dart';
import '../../features/attendance/attendance_records_page.dart';
import '../../features/attendance/attendance_schedules_page.dart';
import '../../features/attendance/attendance_summary_page.dart';
import '../../features/attendance/attendance_tab.dart';
import '../../features/attendance/check_in_page.dart';
import '../../features/attendance/gps_map_page.dart';
import '../../features/attendance/my_attendance_page.dart';
import '../../features/auth/account_page.dart';
import '../../features/auth/consent_page.dart';
import '../../features/auth/login_page.dart';
import '../../features/auth/splash_page.dart';
import '../../features/clustering/cluster_page.dart';
import '../../features/courses/archived_courses_page.dart';
import '../../features/courses/course_hub_page.dart';
import '../../features/courses/course_list_page.dart';
import '../../features/courses/course_settings_page.dart';
import '../../features/courses/course_setup_page.dart';
import '../../features/courses/course_shell.dart';
import '../../features/courses/join_course_page.dart';
import '../../features/discussions/discussion_topic_page.dart';
import '../../features/discussions/discussions_tab.dart';
import '../../features/discussions/message_thread.dart';
import '../../features/exam/exam_list.dart';
import '../../features/exam/exam_monitor_page.dart';
import '../../features/exam/exam_page.dart';
import '../../features/exam/exam_stats_page.dart';
import '../../features/exam/exam_windows.dart';
import '../../features/exam/score_correction_page.dart';
import '../../features/exports/exports_page.dart';
import '../../features/friends/profile_page.dart';
import '../../features/grades/gradebook_page.dart';
import '../../features/grading/grading_page.dart';
import '../../features/home/home_page.dart';
import '../../features/live/class_feedback.dart';
import '../../features/live/live_tab.dart';
import '../../features/live/projector_remote_page.dart';
import '../../features/live/projector_stage.dart';
import '../../features/live/qa_wall.dart';
import '../../features/live/review_page.dart';
import '../../features/onboarding/teacher_faq_page.dart';
import '../../features/peer/peer_projector_page.dart';
import '../../features/roster/enrolment_page.dart';
import '../../features/roster/groups_page.dart';
import '../../features/roster/roster_import_page.dart';
import '../../features/roster/roster_page.dart';
import '../../features/roster/tas_page.dart';
import '../../features/seb/exam_browser.dart';
import '../../features/seb/exam_session_page.dart';
import '../../features/seb/seb_leave_page.dart';
import '../../features/seb/seb_lock.dart';
import '../../features/seb/seb_settings_page.dart' deferred as seb_settings;
import '../../features/slides/slide_presenter_page.dart';
import '../../features/slides/slides_page.dart';
import '../../features/stats/answer_patterns_page.dart';
import '../../features/stats/item_analysis_page.dart';
import '../../features/stats/stats_tab.dart';
import '../../features/study/class_report_page.dart';
import '../../features/study/study_page.dart';
import '../../features/timetable/timetable_page.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/widgets/deferred_part.dart';
import '../auth/auth_state.dart';
import '../auth/session.dart';
import '../layout/list_detail.dart';
import 'app_shell.dart';
import 'guards.dart';
import 'placeholder_page.dart';

import 'routes.dart';

/// Fetches the routes' deferred pages now (tests: see `preloadSebGateParts`).
@visibleForTesting
Future<void> preloadDeferredRoutes() => seb_settings.loadLibrary();

final routerProvider = Provider<GoRouter>((ref) {
  // Root navigator: course pages sit above the top-level shell, full-screen pages (projector) above the
  // course shell.
  final rootNavigatorKey = GlobalKey<NavigatorState>();
  final refresh = ValueNotifier<int>(0);
  ref.listen(authStateProvider, (_, _) => refresh.value++);
  ref.listen(sebLockProvider, (_, _) => refresh.value++);
  ref.listen(openBookExamsProvider, (_, _) => refresh.value++);
  ref.onDispose(refresh.dispose);
  return GoRouter(
    navigatorKey: rootNavigatorKey,
    initialLocation: Routes.splash,
    refreshListenable: refresh,
    // Inside Safe Exam Browser the App stays on its exam first (seb_lock.dart), then the usual sign-in rules apply.
    redirect: (context, state) {
      final auth = ref.read(authStateProvider);
      final exam = auth is SignedIn ? auth.examSession : null;
      return sebLockRedirect(ref.read(sebLockProvider), state.uri) ??
          redirectFor(
            auth,
            state.uri,
            forgetTarget: ref.read(sessionNoticeProvider) == SessionNotice.signedOut,
            examEnded: ref.read(sessionNoticeProvider) == SessionNotice.examEnded,
            examBrowser: ref.read(examBrowserProvider),
            examOpenBook: exam != null && ref.read(openBookExamsProvider).contains(exam.activityId),
          );
    },
    routes: [
      GoRoute(path: Routes.splash, builder: (_, _) => const SplashPage()),
      GoRoute(path: Routes.login, builder: (_, _) => const LoginPage()),
      GoRoute(path: Routes.consent, builder: (_, _) => const ConsentPage()),
      // Safe Exam Browser / Take a Test (docs/05-seb-api.md §4.2, §4.3): an exam-only session's one page, the page once
      // it is over, and the short code a signed-out student types there.
      GoRoute(path: Routes.examSession, builder: (_, _) => const ExamSessionPage()),
      GoRoute(path: Routes.examEnded, builder: (_, _) => const ExamEndedPage()),
      GoRoute(
        path: Routes.examCode,
        builder: (_, state) =>
            ExamCodePage(courseId: state.uri.queryParameters['cid'] ?? '', activityId: state.uri.queryParameters['aid'] ?? ''),
      ),
      GoRoute(path: Routes.teacherFaq, builder: (_, _) => const TeacherFaqPage()),
      // SEB's quit URL, shown only when SEB did not quit on it (docs/05-seb-api.md §7).
      GoRoute(path: sebQuitPath, builder: (_, _) => const SebLeavePage()),
      GoRoute(path: Routes.study, builder: (_, _) => const StudyPage()),
      // Share links `<site>/@username` (SDD §22.13), open signed in or out; `?pass=` comes from a friend pass QR.
      GoRoute(
        path: '/@:username',
        builder: (_, state) => ProfilePage(
          key: ValueKey('profile-${state.pathParameters['username']}'),
          username: state.pathParameters['username']!,
          pass: state.uri.queryParameters['pass'],
        ),
      ),
      // Top level (SDD §16.5): 首頁 / 課程 / 課表 / 帳號, each branch keeping its own state.
      StatefulShellRoute.indexedStack(
        builder: (context, state, shell) => AppShell(shell: shell),
        branches: [
          StatefulShellBranch(
            routes: [GoRoute(path: Routes.home, builder: (_, _) => const HomePage())],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: Routes.courses,
                builder: (_, _) => const CourseListPage(),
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
                      GoRoute(
                        path: 'setup',
                        parentNavigatorKey: rootNavigatorKey,
                        builder: (_, state) => CourseSetupPage(courseId: state.pathParameters['cid']!),
                      ),
                      // An exam on its own page, full screen without the course frame (Safe Exam Browser and Take a
                      // Test start here too, docs/05-seb-api.md §7).
                      GoRoute(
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
                      StatefulShellRoute.indexedStack(
                        parentNavigatorKey: rootNavigatorKey,
                        builder: (context, state, shell) => CourseShell(courseId: state.pathParameters['cid']!, shell: shell),
                        branches: [
                          for (final t in courseTabs)
                            StatefulShellBranch(
                              routes: [
                                GoRoute(
                                  path: t.path,
                                  builder: (context, state) => _coursePage(context, t, state.pathParameters['cid']!),
                                  // Every page below a tab opens full screen above the course frame: one app bar, one back
                                  // button (a page inside the frame showed the course bar and its own on phones).
                                  routes: [
                                    if (t.path == 'roster') ...[
                                      GoRoute(
                                        parentNavigatorKey: rootNavigatorKey,
                                        path: 'import',
                                        builder: (_, state) => RosterImportPage(courseId: state.pathParameters['cid']!),
                                      ),
                                      GoRoute(
                                        parentNavigatorKey: rootNavigatorKey,
                                        path: 'enrolment',
                                        builder: (_, state) => EnrolmentPage(courseId: state.pathParameters['cid']!),
                                      ),
                                      GoRoute(
                                        parentNavigatorKey: rootNavigatorKey,
                                        path: 'groups',
                                        builder: (_, state) => GroupsPage(courseId: state.pathParameters['cid']!),
                                      ),
                                      // T-AUTH-02: course owner manages TAs.
                                      GoRoute(
                                        parentNavigatorKey: rootNavigatorKey,
                                        path: 'tas',
                                        builder: (_, state) => TasPage(courseId: state.pathParameters['cid']!),
                                      ),
                                    ],
                                    if (t.path == 'activities') ...[
                                      GoRoute(
                                        parentNavigatorKey: rootNavigatorKey,
                                        path: 'new',
                                        builder: (_, state) => ActivityEditorPage(courseId: state.pathParameters['cid']!),
                                      ),
                                      // T-QST-14 question import (before :aid so `import` is never read as an id).
                                      GoRoute(
                                        parentNavigatorKey: rootNavigatorKey,
                                        path: 'import',
                                        builder: (_, state) => QuestionImportPage(courseId: state.pathParameters['cid']!),
                                      ),
                                      // In the frame: the activity detail is a pane of the tab (no app bar of its own).
                                      GoRoute(
                                        path: ':aid',
                                        builder: (_, state) => ActivityRoutePage(
                                          courseId: state.pathParameters['cid']!,
                                          activityId: state.pathParameters['aid']!,
                                        ),
                                        routes: [
                                          // T-LIVE-11 review page (staff).
                                          GoRoute(
                                            parentNavigatorKey: rootNavigatorKey,
                                            path: 'review',
                                            builder: (_, state) => ActivityReviewPage(
                                              courseId: state.pathParameters['cid']!,
                                              activityId: state.pathParameters['aid']!,
                                            ),
                                          ),
                                          // M5-F04 exams (staff): grading (T-EXAM-05) and statistics (T-EXAM-06).
                                          GoRoute(
                                            parentNavigatorKey: rootNavigatorKey,
                                            path: 'grading',
                                            builder: (_, state) => GradingPage(
                                              courseId: state.pathParameters['cid']!,
                                              activityId: state.pathParameters['aid']!,
                                              initialUserId: state.uri.queryParameters['user'],
                                              initialItemId: state.uri.queryParameters['item'],
                                            ),
                                          ),
                                          // Open answers grouped by their wording (staff, SDD §22.54).
                                          GoRoute(
                                            parentNavigatorKey: rootNavigatorKey,
                                            path: 'clusters',
                                            builder: (_, state) => ClusterPage(
                                              courseId: state.pathParameters['cid']!,
                                              activityId: state.pathParameters['aid']!,
                                              itemId: state.uri.queryParameters['item'],
                                              reasons: state.uri.queryParameters['source'] == 'reasons',
                                            ),
                                          ),
                                          // Safe Exam Browser settings of the activity (staff).
                                          GoRoute(
                                            parentNavigatorKey: rootNavigatorKey,
                                            path: 'seb',
                                            // Exam security is fetched on first use (Web: its own file).
                                            builder: (context, state) => DeferredPart(
                                              id: 'seb-settings',
                                              pageTitle: AppLocalizations.of(context).sebTitle,
                                              load: seb_settings.loadLibrary,
                                              builder: (_) => seb_settings.SebSettingsPage(
                                                courseId: state.pathParameters['cid']!,
                                                activityId: state.pathParameters['aid']!,
                                              ),
                                            ),
                                          ),
                                          GoRoute(
                                            parentNavigatorKey: rootNavigatorKey,
                                            path: 'exam-stats',
                                            builder: (_, state) => ExamStatsPage(
                                              courseId: state.pathParameters['cid']!,
                                              activityId: state.pathParameters['aid']!,
                                            ),
                                          ),
                                          // 成績更正 (SDD §22.58, staff).
                                          GoRoute(
                                            parentNavigatorKey: rootNavigatorKey,
                                            path: 'corrections',
                                            builder: (_, state) => ScoreCorrectionPage(
                                              courseId: state.pathParameters['cid']!,
                                              activityId: state.pathParameters['aid']!,
                                            ),
                                          ),
                                          // 題目健檢 (SDD §22.35, staff).
                                          GoRoute(
                                            parentNavigatorKey: rootNavigatorKey,
                                            path: 'item-analysis',
                                            builder: (_, state) => ItemAnalysisPage(activityId: state.pathParameters['aid']!),
                                          ),
                                          // 值得查看的作答 (SDD §22.55, staff).
                                          GoRoute(
                                            parentNavigatorKey: rootNavigatorKey,
                                            path: 'answer-patterns',
                                            builder: (_, state) => AnswerPatternsPage(
                                              courseId: state.pathParameters['cid']!,
                                              activityId: state.pathParameters['aid']!,
                                            ),
                                          ),
                                          GoRoute(
                                            parentNavigatorKey: rootNavigatorKey,
                                            path: 'monitor',
                                            builder: (_, state) => ExamMonitorPage(
                                              courseId: state.pathParameters['cid']!,
                                              activityId: state.pathParameters['aid']!,
                                            ),
                                          ),
                                          GoRoute(
                                            parentNavigatorKey: rootNavigatorKey,
                                            path: 'windows',
                                            builder: (_, state) => ExamWindowsPage(
                                              courseId: state.pathParameters['cid']!,
                                              activityId: state.pathParameters['aid']!,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                    if (t.path == 'live') ...[
                                      // Class feedback on the projector (full screen; before `:aid`, which would match it).
                                      GoRoute(
                                        path: 'feedback',
                                        parentNavigatorKey: rootNavigatorKey,
                                        builder: (_, state) => FeedbackProjectorPage(courseId: state.pathParameters['cid']!),
                                      ),
                                      // The anonymous Q&A wall (SDD §22.21): students and staff; the projector for staff.
                                      GoRoute(
                                        path: 'qa',
                                        parentNavigatorKey: rootNavigatorKey,
                                        builder: (_, state) => QaWallPage(courseId: state.pathParameters['cid']!),
                                      ),
                                      GoRoute(
                                        path: 'qa-projector',
                                        parentNavigatorKey: rootNavigatorKey,
                                        builder: (_, state) => QaProjectorPage(courseId: state.pathParameters['cid']!),
                                      ),
                                      // Slides with live questions (SDD §22.51.3, staff).
                                      GoRoute(
                                        path: 'slides',
                                        parentNavigatorKey: rootNavigatorKey,
                                        builder: (_, state) => SlidesPage(courseId: state.pathParameters['cid']!),
                                        routes: [
                                          GoRoute(
                                            path: ':sid',
                                            parentNavigatorKey: rootNavigatorKey,
                                            builder: (_, state) => SlidePresenterPage(
                                              courseId: state.pathParameters['cid']!,
                                              deckId: state.pathParameters['sid']!,
                                            ),
                                          ),
                                        ],
                                      ),
                                      // The phone remote for the projector (SDD §22.51.1, staff).
                                      GoRoute(
                                        path: 'remote',
                                        parentNavigatorKey: rootNavigatorKey,
                                        builder: (_, state) => ProjectorRemotePage(courseId: state.pathParameters['cid']!),
                                      ),
                                      // In the frame: the live console is the tab itself, for one activity.
                                      GoRoute(
                                        path: ':aid',
                                        builder: (_, state) =>
                                            LiveTab(courseId: state.pathParameters['cid']!, activityId: state.pathParameters['aid']),
                                        routes: [
                                          // Full screen for the projector: above the course shell.
                                          GoRoute(
                                            path: 'projector',
                                            parentNavigatorKey: rootNavigatorKey,
                                            builder: (_, state) => ProjectorStage(
                                              courseId: state.pathParameters['cid']!,
                                              activityId: state.pathParameters['aid']!,
                                              // Sets and exams: the item the console was on (SDD §22.25).
                                              initialItem: int.tryParse(state.uri.queryParameters['item'] ?? '') ?? 0,
                                            ),
                                          ),
                                          // M5-F05 peer review ranking for the projector (full screen).
                                          GoRoute(
                                            path: 'peer-projector',
                                            parentNavigatorKey: rootNavigatorKey,
                                            builder: (_, state) => PeerProjectorPage(
                                              courseId: state.pathParameters['cid']!,
                                              activityId: state.pathParameters['aid']!,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                    if (t.path == 'hub') ...[
                                      // A student's 紀錄 entries, each its own page above the course frame.
                                      GoRoute(
                                        parentNavigatorKey: rootNavigatorKey,
                                        path: 'activities',
                                        builder: (context, state) => HubEntryPage(
                                          courseId: state.pathParameters['cid']!,
                                          title: AppLocalizations.of(context).hubActivityResults,
                                          child: ActivitiesTab(courseId: state.pathParameters['cid']!),
                                        ),
                                      ),
                                      GoRoute(
                                        parentNavigatorKey: rootNavigatorKey,
                                        path: 'stats',
                                        builder: (context, state) => HubEntryPage(
                                          courseId: state.pathParameters['cid']!,
                                          title: AppLocalizations.of(context).hubMyStats,
                                          child: StatsTab(courseId: state.pathParameters['cid']!, heading: false),
                                        ),
                                      ),
                                    ],
                                    if (t.path == 'stats') ...[
                                      // T-GRD-03 reuses the attendance summary (also reachable from the attendance tab).
                                      GoRoute(
                                        parentNavigatorKey: rootNavigatorKey,
                                        path: 'attendance',
                                        builder: (_, state) => AttendanceSummaryPage(courseId: state.pathParameters['cid']!),
                                      ),
                                      GoRoute(
                                        parentNavigatorKey: rootNavigatorKey,
                                        path: 'exports',
                                        builder: (_, state) => ExportsPage(courseId: state.pathParameters['cid']!),
                                      ),
                                      GoRoute(
                                        parentNavigatorKey: rootNavigatorKey,
                                        path: 'gradebook',
                                        builder: (_, state) => GradebookPage(courseId: state.pathParameters['cid']!),
                                      ),
                                      // Learning alerts (SDD §22.23), staff only; the daily alert push opens it.
                                      GoRoute(
                                        parentNavigatorKey: rootNavigatorKey,
                                        path: 'alerts',
                                        builder: (_, state) => AlertsPage(courseId: state.pathParameters['cid']!),
                                      ),
                                      // Early-warning draft (SDD §22.60), staff only; opened from the alerts page.
                                      GoRoute(
                                        parentNavigatorKey: rootNavigatorKey,
                                        path: 'early-warning',
                                        builder: (_, state) => EarlyWarningPage(courseId: state.pathParameters['cid']!),
                                      ),
                                      // After-class report (SDD §22.52.4), staff only.
                                      GoRoute(
                                        parentNavigatorKey: rootNavigatorKey,
                                        path: 'class-report',
                                        builder: (_, state) => ClassReportPage(courseId: state.pathParameters['cid']!),
                                      ),
                                    ],
                                    if (t.path == 'assignments') ...[
                                      GoRoute(
                                        parentNavigatorKey: rootNavigatorKey,
                                        path: 'new',
                                        builder: (_, state) => AssignmentEditorPage(courseId: state.pathParameters['cid']!),
                                      ),
                                      GoRoute(
                                        parentNavigatorKey: rootNavigatorKey,
                                        path: ':hid',
                                        builder: (_, state) => AssignmentRoutePage(
                                          courseId: state.pathParameters['cid']!,
                                          assignmentId: state.pathParameters['hid']!,
                                        ),
                                        routes: [
                                          GoRoute(
                                            parentNavigatorKey: rootNavigatorKey,
                                            path: 'edit',
                                            builder: (_, state) => AssignmentEditorPage(
                                              courseId: state.pathParameters['cid']!,
                                              assignmentId: state.pathParameters['hid']!,
                                            ),
                                          ),
                                          // 回饋先行 (SDD §22.61), staff only.
                                          GoRoute(
                                            parentNavigatorKey: rootNavigatorKey,
                                            path: 'feedback-first',
                                            builder: (_, state) => FeedbackFirstPage(
                                              courseId: state.pathParameters['cid']!,
                                              assignmentId: state.pathParameters['hid']!,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                    if (t.path == 'announcements') ...[
                                      GoRoute(
                                        parentNavigatorKey: rootNavigatorKey,
                                        path: 'new',
                                        builder: (_, state) => AnnouncementEditorPage(courseId: state.pathParameters['cid']!),
                                      ),
                                      GoRoute(
                                        parentNavigatorKey: rootNavigatorKey,
                                        path: ':nid',
                                        builder: (_, state) => AnnouncementRoutePage(
                                          courseId: state.pathParameters['cid']!,
                                          announcementId: state.pathParameters['nid']!,
                                        ),
                                        routes: [
                                          GoRoute(
                                            parentNavigatorKey: rootNavigatorKey,
                                            path: 'edit',
                                            builder: (_, state) => AnnouncementEditorPage(
                                              courseId: state.pathParameters['cid']!,
                                              announcementId: state.pathParameters['nid']!,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                    if (t.path == 'discussions') ...[
                                      GoRoute(
                                        parentNavigatorKey: rootNavigatorKey,
                                        path: 'messages/:uid',
                                        builder: (_, state) => MessageThreadPage(
                                          courseId: state.pathParameters['cid']!,
                                          studentId: state.pathParameters['uid']!,
                                        ),
                                      ),
                                      GoRoute(
                                        parentNavigatorKey: rootNavigatorKey,
                                        path: ':did',
                                        builder: (_, state) => DiscussionTopicPage(
                                          courseId: state.pathParameters['cid']!,
                                          topicId: state.pathParameters['did']!,
                                        ),
                                      ),
                                    ],
                                    if (t.path == 'attendance') ...[
                                      // One-tap entry from Home (students): straight to the check-in, above the shell.
                                      GoRoute(
                                        parentNavigatorKey: rootNavigatorKey,
                                        path: 'check-in',
                                        builder: (_, state) => CheckInRoutePage(
                                          courseId: state.pathParameters['cid']!,
                                          autoSheetId: state.uri.queryParameters['sheet'],
                                          linkCode: state.uri.queryParameters['code'],
                                          linkExpiresAt: int.tryParse(state.uri.queryParameters['exp'] ?? ''),
                                        ),
                                      ),
                                      GoRoute(
                                        parentNavigatorKey: rootNavigatorKey,
                                        path: 'summary',
                                        builder: (_, state) => AttendanceSummaryPage(courseId: state.pathParameters['cid']!),
                                      ),
                                      GoRoute(
                                        parentNavigatorKey: rootNavigatorKey,
                                        path: 'schedules',
                                        builder: (_, state) => AttendanceSchedulesPage(courseId: state.pathParameters['cid']!),
                                      ),
                                      GoRoute(
                                        parentNavigatorKey: rootNavigatorKey,
                                        path: 'mine',
                                        builder: (_, state) => MyAttendancePage(courseId: state.pathParameters['cid']!),
                                      ),
                                      GoRoute(
                                        parentNavigatorKey: rootNavigatorKey,
                                        path: ':atid',
                                        builder: (_, state) => AttendanceRecordsPage(
                                          courseId: state.pathParameters['cid']!,
                                          attendanceId: state.pathParameters['atid']!,
                                          mode: state.uri.queryParameters['mode'],
                                        ),
                                        routes: [
                                          GoRoute(
                                            parentNavigatorKey: rootNavigatorKey,
                                            path: 'map',
                                            builder: (_, state) => GpsMapPage(
                                              courseId: state.pathParameters['cid']!,
                                              attendanceId: state.pathParameters['atid']!,
                                            ),
                                          ),
                                          // Full screen for the projector: above the course shell.
                                          GoRoute(
                                            path: 'code',
                                            parentNavigatorKey: rootNavigatorKey,
                                            builder: (_, state) => AttendanceCodePage(
                                              courseId: state.pathParameters['cid']!,
                                              attendanceId: state.pathParameters['atid']!,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ],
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
          ),
          StatefulShellBranch(
            routes: [GoRoute(path: Routes.timetable, builder: (_, _) => const TimetablePage())],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: Routes.me,
                builder: (_, _) => const AccountPage(),
                routes: [
                  GoRoute(
                    path: ':section',
                    redirect: (_, state) => AccountSection.byPath(state.pathParameters['section']) == null ? Routes.me : null,
                    // Wide windows show the menu beside the section: switching sections swaps the page in place.
                    pageBuilder: (context, state) {
                      final page = AccountPage(section: AccountSection.byPath(state.pathParameters['section']));
                      return ListDetail.isSideBySide(context)
                          ? NoTransitionPage(key: state.pageKey, child: page)
                          : MaterialPage(key: state.pageKey, child: page);
                    },
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    ],
  );
});

Widget _coursePage(BuildContext context, CourseTab tab, String cid) => switch (tab.path) {
  'settings' => CourseSettingsPage(courseId: cid),
  'roster' => RosterPage(courseId: cid),
  'attendance' => AttendanceTab(courseId: cid),
  'assignments' => AssignmentsTab(courseId: cid),
  'live' => LiveTab(courseId: cid),
  'activities' => ActivitiesTab(courseId: cid),
  'exams' => ExamsTab(courseId: cid),
  'stats' => StatsTab(courseId: cid),
  'announcements' => AnnouncementsTab(courseId: cid),
  'discussions' => DiscussionsTab(courseId: cid),
  'hub' => CourseHubPage(courseId: cid),
  _ => PlaceholderPage(tab.label(AppLocalizations.of(context))),
};
