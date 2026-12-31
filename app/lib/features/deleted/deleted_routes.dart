import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/routing/keyed_route.dart';
import 'deleted_page.dart';

/// Nested under the course tab `settings`; full screen above the course frame.
List<RouteBase> deletedRoutes(GlobalKey<NavigatorState> rootNavigatorKey) => [
  KeyedRoute(
    parentNavigatorKey: rootNavigatorKey,
    path: 'deleted',
    builder: (_, state) => DeletedPage(courseId: state.pathParameters['cid']!),
  ),
];
