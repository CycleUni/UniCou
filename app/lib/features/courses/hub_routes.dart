import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/routing/keyed_route.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../activities/activities_tab.dart';
import '../courses/course_hub_page.dart';
import '../stats/my_stats_view.dart' show MyGradeSection;
import '../stats/stats_tab.dart';

/// A student's Records entries, nested under the course tab `hub`. Every page opens full screen above the course frame
/// ([rootNavigatorKey]). Paths are part of the deep-link contract (`test/core/routing/route_paths_test.dart`).
List<RouteBase> hubRoutes(GlobalKey<NavigatorState> rootNavigatorKey) => [
  // A student's Records entries, each its own page above the course frame.
  // D29: coursework grades — the grade card alone (placeholder until released, D28), back to the hub.
  KeyedRoute(
    parentNavigatorKey: rootNavigatorKey,
    path: 'grades',
    builder: (context, state) => HubEntryPage(
      courseId: state.pathParameters['cid']!,
      title: AppLocalizations.of(context).gradeTab,
      child: PageInsets(
        width: PageWidth.form,
        padding: const EdgeInsets.all(16).clearOfBottom(context),
        builder: (context, padding) => ListView(
          key: const ValueKey('hub-grades'),
          padding: padding,
          children: [MyGradeSection(courseId: state.pathParameters['cid']!)],
        ),
      ),
    ),
  ),
  KeyedRoute(
    parentNavigatorKey: rootNavigatorKey,
    path: 'activities',
    builder: (context, state) => HubEntryPage(
      courseId: state.pathParameters['cid']!,
      title: AppLocalizations.of(context).hubActivityResults,
      child: ActivitiesTab(courseId: state.pathParameters['cid']!, base: 'hub/activities'),
    ),
    routes: [
      KeyedRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: ':aid',
        builder: (_, state) => ActivityRoutePage(courseId: state.pathParameters['cid']!, activityId: state.pathParameters['aid']!),
      ),
    ],
  ),
  KeyedRoute(
    parentNavigatorKey: rootNavigatorKey,
    path: 'stats',
    builder: (context, state) => HubEntryPage(
      courseId: state.pathParameters['cid']!,
      title: AppLocalizations.of(context).tabStats,
      child: StatsTab(courseId: state.pathParameters['cid']!, heading: false),
    ),
  ),
];
