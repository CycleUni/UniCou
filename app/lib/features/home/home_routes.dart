import 'package:go_router/go_router.dart';

import '../../core/routing/routes.dart';
import '../home/home_page.dart';

StatefulShellBranch homeBranch() => StatefulShellBranch(
  routes: [GoRoute(path: Routes.home, builder: (_, _) => const HomePage())],
);
