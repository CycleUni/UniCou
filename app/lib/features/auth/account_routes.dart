import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/layout/list_detail.dart';
import '../../core/routing/routes.dart';
import '../auth/account_page.dart';

StatefulShellBranch accountBranch() => StatefulShellBranch(
  routes: [
    GoRoute(
      path: Routes.me,
      builder: (_, _) => const AccountPage(),
      routes: [
        GoRoute(
          path: ':section',
          redirect: (_, state) => AccountSection.byPath(state.pathParameters['section']) == null ? Routes.me : null,
          // Wide windows show the menu beside the section: switching sections swaps the page in place.
          pageBuilder: (context, state) {
            final page = AccountPage(section: AccountSection.byPath(state.pathParameters['section']));
            return ListDetail.isSideBySide(context)
                ? NoTransitionPage(key: state.pageKey, child: page)
                : MaterialPage(key: state.pageKey, child: page);
          },
        ),
      ],
    ),
  ],
);
