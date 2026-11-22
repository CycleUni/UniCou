import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/app.dart';
import 'package:unicou_app/core/auth/auth_state.dart';
import 'package:unicou_app/core/routing/router.dart';
import 'package:unicou_app/features/auth/login_page.dart';
import 'package:unicou_app/features/live/live_tab.dart';
import 'package:unicou_app/features/stats/stats_tab.dart';

import '../../helpers/fake_api.dart';

/// Fake backend that never resolves the session on its own: tests drive the auth state directly.
Future<ProviderContainer> boot(WidgetTester tester, {Size size = const Size(390, 844)}) async {
  tester.view.physicalSize = size * tester.view.devicePixelRatio;
  addTearDown(tester.view.resetPhysicalSize);
  final api = FakeApi({
    'GET /me': (o) async => FakeResponse.error(503, 'common.errUnavailable'),
    'GET /courses': (o) async => json({'results': <Object>[]}),
    'GET /courses/c1': (o) async =>
        json({'id': 'c1', 'title': '微積分', 'role': 'owner', 'rev': 0, 'join_code': 'ABC123', 'join_code_enabled': true}),
  });
  await api.store.save(const SessionTokens(accessToken: 'at', refreshToken: 'rt'));
  await tester.pumpWidget(ProviderScope(overrides: api.overrides(), child: const UniCouApp()));
  return ProviderScope.containerOf(tester.element(find.byType(UniCouApp)));
}

void main() {
  testWidgets('signed out lands on login; signing in returns to the deep link', (tester) async {
    final c = await boot(tester);
    c.read(routerProvider).go('/courses/c1/stats');
    await tester.pump();
    c.read(authStateProvider.notifier).set(const SignedOut());
    await tester.pumpAndSettle();
    expect(find.byType(LoginPage), findsOneWidget);
    c.read(authStateProvider.notifier).set(const SignedIn(userId: 'u', role: GlobalRole.teacher, displayName: 'T'));
    await tester.pumpAndSettle();
    expect(find.byType(StatsTab), findsOneWidget);
    // The course list under the course page (parent route) starts its request in the last frame.
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets('/courses/:cid opens the first tab; tabs keep their own state (StatefulShellRoute)', (tester) async {
    final c = await boot(tester);
    c.read(authStateProvider.notifier).set(const SignedIn(userId: 'u', role: GlobalRole.teacher, displayName: 'T'));
    await tester.pumpAndSettle();
    c.read(routerProvider).go('/courses/c1');
    await pumpFrames(tester);
    expect(find.byType(LiveTab), findsOneWidget);
    await tester.tap(find.text('統計'));
    await tester.pumpAndSettle();
    expect(find.byType(StatsTab), findsOneWidget);
    expect(c.read(routerProvider).routerDelegate.currentConfiguration.uri.path, '/courses/c1/stats');
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(GoRouter.of(tester.element(find.byType(StatsTab))), isNotNull);
  });
}
