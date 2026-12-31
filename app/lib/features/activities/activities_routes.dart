import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/routing/keyed_route.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/widgets/deferred_part.dart';
import '../activities/activities_tab.dart';
import '../activities/question_bank_page.dart';
import '../activities/question_import_page.dart';
import '../clustering/cluster_page.dart';
import '../exam/exam_appeals_page.dart';
import '../exam/exam_monitor_page.dart';
import '../exam/exam_stats_page.dart';
import '../exam/exam_windows.dart';
import '../exam/score_correction_page.dart';
import '../grading/grading_page.dart';
import '../live/review_page.dart';
import '../seb/seb_settings_page.dart' deferred as seb_settings;
import '../stats/answer_patterns_page.dart';
import '../stats/item_analysis_page.dart';

/// The activities tab's pages: the editor, question import, and an activity's staff pages, nested under the course tab `activities`. Every page opens full screen above the course frame
/// ([rootNavigatorKey]). Paths are part of the deep-link contract (`test/core/routing/route_paths_test.dart`).
List<RouteBase> activityRoutes(GlobalKey<NavigatorState> rootNavigatorKey) => [
  KeyedRoute(
    parentNavigatorKey: rootNavigatorKey,
    path: 'new',
    builder: (_, state) => ActivityEditorPage(
      courseId: state.pathParameters['cid']!,
      initialKind: state.uri.queryParameters['kind'] == 'exam' ? 'exam' : 'question',
    ),
  ),
  // T-QST-14 question import (before :aid so `import` is never read as an id).
  KeyedRoute(
    parentNavigatorKey: rootNavigatorKey,
    path: 'import',
    builder: (_, state) => QuestionImportPage(courseId: state.pathParameters['cid']!),
  ),
  // Full screen like every other detail page: it has its own bar, and the course's above it made two back buttons.
  KeyedRoute(
    parentNavigatorKey: rootNavigatorKey,
    path: ':aid',
    builder: (_, state) => ActivityRoutePage(courseId: state.pathParameters['cid']!, activityId: state.pathParameters['aid']!),
    routes: [
      // T-LIVE-11 review page (staff).
      KeyedRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: 'review',
        builder: (_, state) => ActivityReviewPage(courseId: state.pathParameters['cid']!, activityId: state.pathParameters['aid']!),
      ),
      // M5-F04 exams (staff): grading (T-EXAM-05) and statistics (T-EXAM-06).
      KeyedRoute(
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
      KeyedRoute(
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
      KeyedRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: 'seb',
        // Exam security is fetched on first use (Web: its own file).
        builder: (context, state) => DeferredPart(
          id: 'seb-settings',
          pageTitle: AppLocalizations.of(context).sebTitle,
          load: seb_settings.loadLibrary,
          builder: (_) => seb_settings.SebSettingsPage(courseId: state.pathParameters['cid']!, activityId: state.pathParameters['aid']!),
        ),
      ),
      KeyedRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: 'exam-stats',
        builder: (_, state) => ExamStatsPage(courseId: state.pathParameters['cid']!, activityId: state.pathParameters['aid']!),
      ),
      // Score correction (SDD §22.58, staff).
      KeyedRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: 'corrections',
        builder: (_, state) => ScoreCorrectionPage(courseId: state.pathParameters['cid']!, activityId: state.pathParameters['aid']!),
      ),
      // Appeals (SDD §22.58.7, staff).
      KeyedRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: 'appeals',
        builder: (_, state) => ExamAppealsPage(courseId: state.pathParameters['cid']!, activityId: state.pathParameters['aid']!),
      ),
      // Question checkup (SDD §22.35, staff).
      KeyedRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: 'item-analysis',
        builder: (_, state) => ItemAnalysisPage(activityId: state.pathParameters['aid']!),
      ),
      // Answers worth reviewing (SDD §22.55, staff).
      KeyedRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: 'answer-patterns',
        builder: (_, state) => AnswerPatternsPage(courseId: state.pathParameters['cid']!, activityId: state.pathParameters['aid']!),
      ),
      KeyedRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: 'monitor',
        builder: (_, state) => ExamMonitorPage(courseId: state.pathParameters['cid']!, activityId: state.pathParameters['aid']!),
      ),
      KeyedRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: 'windows',
        builder: (_, state) => ExamWindowsPage(courseId: state.pathParameters['cid']!, activityId: state.pathParameters['aid']!),
      ),
    ],
  ),
];

/// Fetches the activity pages' deferred parts now (tests: see `preloadDeferredRoutes`).
Future<void> preloadActivityRoutes() => seb_settings.loadLibrary();
