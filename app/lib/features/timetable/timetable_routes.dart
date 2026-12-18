import 'package:go_router/go_router.dart';

import '../../core/routing/routes.dart';
import '../timetable/timetable_page.dart';

StatefulShellBranch timetableBranch() => StatefulShellBranch(
  routes: [GoRoute(path: Routes.timetable, builder: (_, _) => const TimetablePage())],
);
