import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import '../activities/activities_tab.dart';
import '../courses/course_hub_page.dart';
import '../stats/stats_tab.dart';

/// A student's 紀錄 entries, nested under the course tab `hub`. Every page opens full screen above the course frame
/// ([rootNavigatorKey]). Paths are part of the deep-link contract (`test/core/routing/route_paths_test.dart`).
List<RouteBase> hubRoutes(GlobalKey<NavigatorState> rootNavigatorKey) => [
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
];
