import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../auth/auth_state.dart';
import '../layout/adaptive_scaffold.dart';
import 'guards.dart';
import 'placeholder_page.dart';
import 'routes.dart';

/// Course tabs kept alive by StatefulShellRoute (SDD §16.4): each keeps its own scroll and state.
const courseTabs = [
  (path: 'live', label: '即時', icon: Icons.bolt_outlined),
  (path: 'activities', label: '題目', icon: Icons.quiz_outlined),
  (path: 'attendance', label: '點名', icon: Icons.how_to_reg_outlined),
  (path: 'roster', label: '名單', icon: Icons.people_outline),
  (path: 'stats', label: '統計', icon: Icons.bar_chart_outlined),
];

final routerProvider = Provider<GoRouter>((ref) {
  final refresh = ValueNotifier<int>(0);
  ref.listen(authStateProvider, (_, _) => refresh.value++);
  ref.onDispose(refresh.dispose);
  return GoRouter(
    initialLocation: Routes.splash,
    refreshListenable: refresh,
    redirect: (context, state) => redirectFor(ref.read(authStateProvider), state.uri),
    routes: [
      GoRoute(
        path: Routes.splash,
        builder: (_, _) => const Scaffold(body: Center(child: CircularProgressIndicator())),
      ),
      GoRoute(path: Routes.login, builder: (_, _) => const PlaceholderPage('登入')),
      GoRoute(path: Routes.register, builder: (_, _) => const PlaceholderPage('註冊')),
      GoRoute(path: Routes.activate, builder: (_, _) => const PlaceholderPage('啟用帳號')),
      GoRoute(path: Routes.resetPassword, builder: (_, _) => const PlaceholderPage('重設密碼')),
      GoRoute(path: Routes.verifyEmail, builder: (_, _) => const PlaceholderPage('驗證 Email')),
      GoRoute(
        path: Routes.courses,
        builder: (_, _) => const PlaceholderPage('我的課程'),
        routes: [
          GoRoute(path: 'join', builder: (_, _) => const PlaceholderPage('加入課程')),
          // :cid lives on the parent so each branch's default route is parameter-free (go_router rule).
          GoRoute(
            path: ':cid',
            redirect: (_, state) => state.uri.pathSegments.length == 2 ? '${state.uri.path}/${courseTabs.first.path}' : null,
            routes: [
              StatefulShellRoute.indexedStack(
                builder: (context, state, shell) => AdaptiveScaffold(
                  title: const Text('課程'),
                  selectedIndex: shell.currentIndex,
                  onDestinationSelected: (i) => shell.goBranch(i, initialLocation: i == shell.currentIndex),
                  destinations: [for (final t in courseTabs) AdaptiveDestination(icon: t.icon, label: t.label)],
                  body: shell,
                ),
                branches: [
                  for (final t in courseTabs)
                    StatefulShellBranch(
                      routes: [GoRoute(path: t.path, builder: (_, _) => PlaceholderPage(t.label))],
                    ),
                ],
              ),
            ],
          ),
        ],
      ),
      GoRoute(path: Routes.me, builder: (_, _) => const PlaceholderPage('個人設定')),
      GoRoute(path: Routes.adminUsers, builder: (_, _) => const PlaceholderPage('使用者管理')),
      GoRoute(path: Routes.adminAudit, builder: (_, _) => const PlaceholderPage('稽核紀錄')),
    ],
  );
});
