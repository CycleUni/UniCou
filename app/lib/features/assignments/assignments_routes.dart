import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/routing/keyed_route.dart';
import '../assignments/assignment_editor_page.dart';
import '../assignments/assignments_tab.dart';
import '../assignments/feedback_first_page.dart';

/// The assignments tab's pages, nested under the course tab `assignments`. Every page opens full screen above the course frame
/// ([rootNavigatorKey]). Paths are part of the deep-link contract (`test/core/routing/route_paths_test.dart`).
List<RouteBase> assignmentRoutes(GlobalKey<NavigatorState> rootNavigatorKey) => [
  KeyedRoute(
    parentNavigatorKey: rootNavigatorKey,
    path: 'new',
    builder: (_, state) => AssignmentEditorPage(courseId: state.pathParameters['cid']!),
  ),
  KeyedRoute(
    parentNavigatorKey: rootNavigatorKey,
    path: ':hid',
    builder: (_, state) => AssignmentRoutePage(courseId: state.pathParameters['cid']!, assignmentId: state.pathParameters['hid']!),
    routes: [
      KeyedRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: 'edit',
        builder: (_, state) => AssignmentEditorPage(courseId: state.pathParameters['cid']!, assignmentId: state.pathParameters['hid']!),
      ),
      // Feedback first (SDD §22.61), staff only.
      KeyedRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: 'feedback-first',
        builder: (_, state) => FeedbackFirstPage(courseId: state.pathParameters['cid']!, assignmentId: state.pathParameters['hid']!),
      ),
    ],
  ),
];
