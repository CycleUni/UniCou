import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/routing/keyed_route.dart';
import '../announcements/announcement_detail.dart';
import '../announcements/announcement_editor_page.dart';

/// The announcements tab's pages, nested under the course tab `announcements`. Every page opens full screen above the course frame
/// ([rootNavigatorKey]). Paths are part of the deep-link contract (`test/core/routing/route_paths_test.dart`).
List<RouteBase> announcementRoutes(GlobalKey<NavigatorState> rootNavigatorKey) => [
  KeyedRoute(
    parentNavigatorKey: rootNavigatorKey,
    path: 'new',
    builder: (_, state) => AnnouncementEditorPage(courseId: state.pathParameters['cid']!),
  ),
  KeyedRoute(
    parentNavigatorKey: rootNavigatorKey,
    path: ':nid',
    builder: (_, state) => AnnouncementRoutePage(courseId: state.pathParameters['cid']!, announcementId: state.pathParameters['nid']!),
    routes: [
      KeyedRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: 'edit',
        builder: (_, state) => AnnouncementEditorPage(courseId: state.pathParameters['cid']!, announcementId: state.pathParameters['nid']!),
      ),
    ],
  ),
];
