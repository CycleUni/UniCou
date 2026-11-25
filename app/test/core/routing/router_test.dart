import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/app.dart';
import 'package:unicou_app/core/auth/auth_state.dart';
import 'package:unicou_app/core/layout/adaptive_scaffold.dart';
import 'package:unicou_app/core/routing/router.dart';
import 'package:unicou_app/features/auth/account_page.dart';
import 'package:unicou_app/features/auth/login_page.dart';
import 'package:unicou_app/features/courses/course_list_page.dart';
import 'package:unicou_app/features/home/home_page.dart';
import 'package:unicou_app/features/live/live_tab.dart';
import 'package:unicou_app/features/stats/stats_tab.dart';
import 'package:unicou_app/features/timetable/timetable_page.dart';

import '../../helpers/course_fixtures.dart';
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
  topLevelShellTests();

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
    await tester.tap(find.text('管理'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('hub-stats')));
    await tester.pumpAndSettle();
    expect(find.byType(StatsTab), findsOneWidget);
    expect(c.read(routerProvider).routerDelegate.currentConfiguration.uri.path, '/courses/c1/stats');
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(GoRouter.of(tester.element(find.byType(StatsTab))), isNotNull);
  });
}

void topLevelShellTests() {
  group('top-level shell', () {
    testWidgets('signed in without a target lands on /home; compact shows the four destinations in a bottom bar', (tester) async {
      final api = await signedInApi(courseRoutes());
      final c = await bootApp(tester, api);
      expect(currentPath(c), '/home');
      expect(find.byType(HomePage), findsOneWidget);
      final bar = find.byType(NavigationBar);
      expect(bar, findsOneWidget);
      for (final label in ['首頁', '課程', '課表', '帳號']) {
        expect(find.descendant(of: bar, matching: find.text(label)), findsOneWidget);
      }
    });

    testWidgets('medium: a navigation rail; large: a drawer', (tester) async {
      final api = await signedInApi(courseRoutes());
      await bootApp(tester, api, size: const Size(800, 900));
      expect(find.byType(NavigationRail), findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing);
      await tester.pumpWidget(const SizedBox());
      final api2 = await signedInApi(courseRoutes());
      await bootApp(tester, api2, size: const Size(1280, 900));
      expect(find.byType(DesktopSidebar), findsOneWidget);
    });

    testWidgets('large: the top bar has a user menu with account, language and sign out; phones have none', (tester) async {
      final api = await signedInApi(courseRoutes());
      await bootApp(tester, api, size: const Size(1280, 900));
      expect(find.byKey(const ValueKey('desktop-top-bar')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('user-menu')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('user-menu-account')), findsOneWidget);
      expect(find.byKey(const ValueKey('user-menu-language-en')), findsOneWidget);
      expect(find.byKey(const ValueKey('user-menu-logout')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      final api2 = await signedInApi(courseRoutes());
      await bootApp(tester, api2, size: const Size(400, 800));
      expect(find.byKey(const ValueKey('user-menu')), findsNothing);
    });

    testWidgets('destinations switch branches and each keeps its state', (tester) async {
      final api = await signedInApi(
        courseRoutes(
          list: [
            {
              ...courseSummary('c1', '微積分'),
              'meetings': [
                {'id': 'm1', 'weekday': 3, 'start_time': '10:00', 'end_time': '12:00', 'location': null},
              ],
            },
          ],
        ),
      );
      final c = await bootApp(tester, api);
      await tester.tap(find.text('課表'));
      await tester.pumpAndSettle();
      expect(currentPath(c), '/timetable');
      expect(find.byType(TimetablePage), findsOneWidget);
      // The week is the default; switch to the day view so there is state worth keeping.
      await tester.tap(find.byKey(const ValueKey('timetable-toggle-view')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('timetable-day-3')));
      await tester.pumpAndSettle();
      expect(find.text('10:00'), findsOneWidget);
      expect(find.text('12:00'), findsOneWidget);

      await tester.tap(find.text('帳號'));
      await tester.pumpAndSettle();
      expect(currentPath(c), '/me');
      expect(find.byType(AccountPage), findsOneWidget);
      expect(find.byType(BackButton), findsNothing);

      await tester.tap(find.text('課表'));
      await tester.pumpAndSettle();
      // Still on Wednesday (state kept by the StatefulShellRoute branch).
      expect(tester.widget<ChoiceChip>(find.byKey(const ValueKey('timetable-day-3'))).selected, isTrue);
    });

    testWidgets('course pages open full screen above the shell; back returns to the course list', (tester) async {
      final api = await signedInApi(courseRoutes(list: [courseSummary('c1', '微積分')]));
      final c = await bootApp(tester, api, location: '/courses');
      expect(find.byType(CourseListPage), findsOneWidget);
      await tester.tap(find.text('微積分'));
      await pumpFrames(tester);
      expect(currentPath(c), '/courses/c1/live');
      // Let the page transition finish: the shell is then covered (offstage).
      await pumpFrames(tester, 20);
      expect(find.byKey(const ValueKey('app-shell')), findsNothing);
      // The course shell's own bottom bar (course tabs), not the top-level one.
      expect(find.descendant(of: find.byType(NavigationBar), matching: find.text('首頁')), findsNothing);
      expect(find.descendant(of: find.byType(NavigationBar), matching: find.text('即時')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('back-to-courses')));
      await tester.pumpAndSettle();
      expect(currentPath(c), '/courses');
      expect(find.byKey(const ValueKey('app-shell')), findsOneWidget);
    });

    testWidgets('course tab navigation still works on every breakpoint', (tester) async {
      for (final size in [const Size(390, 844), const Size(800, 900), const Size(1280, 900)]) {
        final api = await signedInApi(courseRoutes());
        final c = await bootApp(tester, api, location: '/courses/c1/announcements', size: size);
        if (size.width < 600) {
          await tester.tap(find.text('管理').last); // phones: stats sit behind the hub slot
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('hub-stats')));
        } else {
          await tester.tap(find.text('統計').last);
        }
        await tester.pumpAndSettle();
        expect(currentPath(c), '/courses/c1/stats', reason: '$size');
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('admins reach the admin pages from the account page; back returns to it', (tester) async {
      final api = await signedInApi({
        ...courseRoutes(),
        'GET /admin/users': (o) async => json({'results': <Object>[], 'next_cursor': null}),
      }, me: meJson(role: 'admin'));
      final c = await bootApp(tester, api, location: '/me');
      await tester.tap(find.byKey(const ValueKey('account-admin')));
      await tester.pumpAndSettle();
      expect(currentPath(c), '/admin/users');
      await tester.tap(find.byKey(const ValueKey('admin-back')));
      await tester.pumpAndSettle();
      expect(currentPath(c), '/me');
    });

    testWidgets('non-admins have no admin entry', (tester) async {
      final api = await signedInApi(courseRoutes());
      await bootApp(tester, api, location: '/me');
      expect(find.byKey(const ValueKey('account-admin')), findsNothing);
    });
  });
}
