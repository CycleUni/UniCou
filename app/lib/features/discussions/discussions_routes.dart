import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/routing/keyed_route.dart';
import '../discussions/discussion_topic_page.dart';
import '../discussions/message_thread.dart';

/// The discussions tab's pages, nested under the course tab `discussions`. Every page opens full screen above the course frame
/// ([rootNavigatorKey]). Paths are part of the deep-link contract (`test/core/routing/route_paths_test.dart`).
List<RouteBase> discussionRoutes(GlobalKey<NavigatorState> rootNavigatorKey) => [
  KeyedRoute(
    parentNavigatorKey: rootNavigatorKey,
    path: 'messages/:uid',
    builder: (_, state) => MessageThreadPage(courseId: state.pathParameters['cid']!, studentId: state.pathParameters['uid']!),
  ),
  KeyedRoute(
    parentNavigatorKey: rootNavigatorKey,
    path: ':did',
    builder: (_, state) => DiscussionTopicPage(courseId: state.pathParameters['cid']!, topicId: state.pathParameters['did']!),
  ),
];
