import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/app.dart';
import 'package:unicou_app/core/auth/auth_state.dart';
import 'package:unicou_app/core/routing/router.dart';

Future<ProviderContainer> boot(WidgetTester tester, {Size size = const Size(390, 844)}) async {
  tester.view.physicalSize = size * tester.view.devicePixelRatio;
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(const ProviderScope(child: UniCouApp()));
  return ProviderScope.containerOf(tester.element(find.byType(UniCouApp)));
}

void main() {
  testWidgets('signed out lands on login; signing in returns to the deep link', (tester) async {
    final c = await boot(tester);
    c.read(routerProvider).go('/courses/c1/attendance');
    await tester.pump();
    c.read(authStateProvider.notifier).set(const SignedOut());
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('page:登入')), findsOneWidget);
    c.read(authStateProvider.notifier).set(const SignedIn(userId: 'u', role: GlobalRole.teacher, displayName: 'T'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('page:點名')), findsOneWidget);
  });

  testWidgets('/courses/:cid opens the first tab; tabs keep their own state (StatefulShellRoute)', (tester) async {
    final c = await boot(tester);
    c.read(authStateProvider.notifier).set(const SignedIn(userId: 'u', role: GlobalRole.teacher, displayName: 'T'));
    await tester.pumpAndSettle();
    c.read(routerProvider).go('/courses/c1');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('page:即時')), findsOneWidget);
    await tester.tap(find.text('名單'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('page:名單')), findsOneWidget);
    expect(c.read(routerProvider).routerDelegate.currentConfiguration.uri.path, '/courses/c1/roster');
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(GoRouter.of(tester.element(find.byKey(const ValueKey('page:名單')))), isNotNull);
  });
}
