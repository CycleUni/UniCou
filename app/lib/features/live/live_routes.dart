import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/routing/keyed_route.dart';
import '../live/class_feedback.dart';
import '../live/live_tab.dart';
import '../live/projector_remote_page.dart';
import '../live/projector_stage.dart';
import '../live/qa_wall.dart';
import '../peer/peer_projector_page.dart';
import '../slides/slide_presenter_page.dart';
import '../slides/slides_page.dart';

/// The live tab's pages: projector, Q&A wall, slides and remote, nested under the course tab `live`. Every page opens full screen above the course frame
/// ([rootNavigatorKey]). Paths are part of the deep-link contract (`test/core/routing/route_paths_test.dart`).
List<RouteBase> liveRoutes(GlobalKey<NavigatorState> rootNavigatorKey) => [
  // Class feedback on the projector (full screen; before `:aid`, which would match it).
  KeyedRoute(
    path: 'feedback',
    parentNavigatorKey: rootNavigatorKey,
    builder: (_, state) => FeedbackProjectorPage(courseId: state.pathParameters['cid']!),
  ),
  // The anonymous Q&A wall (SDD §22.21): students and staff; the projector for staff.
  KeyedRoute(
    path: 'qa',
    parentNavigatorKey: rootNavigatorKey,
    builder: (_, state) => QaWallPage(courseId: state.pathParameters['cid']!),
  ),
  KeyedRoute(
    path: 'qa-projector',
    parentNavigatorKey: rootNavigatorKey,
    builder: (_, state) => QaProjectorPage(courseId: state.pathParameters['cid']!),
  ),
  // Slides with live questions (SDD §22.51.3, staff).
  KeyedRoute(
    path: 'slides',
    parentNavigatorKey: rootNavigatorKey,
    builder: (_, state) => SlidesPage(courseId: state.pathParameters['cid']!),
    routes: [
      KeyedRoute(
        path: ':sid',
        parentNavigatorKey: rootNavigatorKey,
        builder: (_, state) => SlidePresenterPage(courseId: state.pathParameters['cid']!, deckId: state.pathParameters['sid']!),
      ),
    ],
  ),
  // The phone remote for the projector (SDD §22.51.1, staff).
  KeyedRoute(
    path: 'remote',
    parentNavigatorKey: rootNavigatorKey,
    builder: (_, state) => ProjectorRemotePage(courseId: state.pathParameters['cid']!),
  ),
  // In the frame: the live console is the tab itself, for one activity.
  KeyedRoute(
    path: ':aid',
    builder: (_, state) => LiveTab(courseId: state.pathParameters['cid']!, activityId: state.pathParameters['aid']),
    routes: [
      // Full screen for the projector: above the course shell.
      KeyedRoute(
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
      KeyedRoute(
        path: 'peer-projector',
        parentNavigatorKey: rootNavigatorKey,
        builder: (_, state) => PeerProjectorPage(courseId: state.pathParameters['cid']!, activityId: state.pathParameters['aid']!),
      ),
    ],
  ),
];
