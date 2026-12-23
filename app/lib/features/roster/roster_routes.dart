import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/routing/keyed_route.dart';
import '../roster/enrolment_page.dart';
import '../roster/groups_page.dart';
import '../roster/roster_import_page.dart';
import '../roster/tas_page.dart';

/// The roster tab's sub-pages, nested under the course tab `roster`. Every page opens full screen above the course frame
/// ([rootNavigatorKey]). Paths are part of the deep-link contract (`test/core/routing/route_paths_test.dart`).
List<RouteBase> rosterRoutes(GlobalKey<NavigatorState> rootNavigatorKey) => [
  KeyedRoute(
    parentNavigatorKey: rootNavigatorKey,
    path: 'import',
    builder: (_, state) => RosterImportPage(courseId: state.pathParameters['cid']!),
  ),
  KeyedRoute(
    parentNavigatorKey: rootNavigatorKey,
    path: 'enrolment',
    builder: (_, state) => EnrolmentPage(courseId: state.pathParameters['cid']!),
  ),
  KeyedRoute(
    parentNavigatorKey: rootNavigatorKey,
    path: 'groups',
    builder: (_, state) => GroupsPage(courseId: state.pathParameters['cid']!),
  ),
  // T-AUTH-02: course owner manages TAs.
  KeyedRoute(
    parentNavigatorKey: rootNavigatorKey,
    path: 'tas',
    builder: (_, state) => TasPage(courseId: state.pathParameters['cid']!),
  ),
];
