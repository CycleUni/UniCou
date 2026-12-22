import 'package:go_router/go_router.dart';

import '../../core/routing/routes.dart';
import 'notifications_page.dart';

/// The notification center, above the top-level shell like the study page: the home bell, the
/// desktop sidebar and a push deep link all land here, and back returns to where they were.
final notificationsRoute = GoRoute(path: Routes.notifications, builder: (_, _) => const NotificationsPage());
