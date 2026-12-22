import 'package:flutter/services.dart';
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
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

/// Fake backend that never resolves the session on its own: tests drive the auth state directly.
Future<ProviderContainer> boot(WidgetTester tester, {Size size = const Size(390, 844)}) async {
  tester.view.physicalSize = size * tester.view.devicePixelRatio;
  addTearDown(tester.view.resetPhysicalSize);
  final api = FakeApi({
    'GET /me': (o) async => FakeResponse.error(503, 'common.errUnavailable'),
    'GET /me/home': (o) async => json(homeJson()),
    'GET /courses': (o) async => json({'results': <Object>[]}),
    // The course frame opens the live socket on every tab; without a ticket route the fake 404
    // reads as forbidden and the frame replaces the whole page (see courseRoutes).
    ...liveTicketRoutes(),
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
    expect(find.byType(UContents), findsOneWidget);
    expect(GoRouter.of(tester.element(find.byType(StatsTab))), isNotNull);
  });

  testWidgets('the browser title follows the page in front, not the home branch kept in the background', (tester) async {
    final titles = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'SystemChrome.setApplicationSwitcherDescription') {
        titles.add((call.arguments as Map<Object?, Object?>)['label']! as String);
      }
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    final c = await boot(tester);
    c.read(authStateProvider.notifier).set(const SignedIn(userId: 'u', role: GlobalRole.teacher, displayName: 'T'));
    await tester.pumpAndSettle();
    expect(titles.last, '首頁 · UniCou');
    c.read(routerProvider).go('/courses');
    await tester.pumpAndSettle();
    expect(titles.last, isNot('首頁 · UniCou'));
    expect(titles.last, endsWith(' · UniCou'));
    final courses = titles.last;
    c.read(routerProvider).go('/home');
    await tester.pumpAndSettle();
    expect(titles.last, '首頁 · UniCou');
    c.read(routerProvider).go('/courses');
    await tester.pumpAndSettle();
    expect(titles.last, courses);
  });
}

void topLevelShellTests() {
  group('top-level shell', () {
    testWidgets('signed in without a target lands on /home; compact shows the four destinations in a bottom bar', (tester) async {
      final api = await signedInApi(courseRoutes());
      final c = await bootApp(tester, api);
      expect(currentPath(c), '/home');
      expect(find.byType(HomePage), findsOneWidget);
      final bar = find.byType(UNavBar);
      expect(bar, findsOneWidget);
      for (final label in ['首頁', '課程', '題目', '課表']) {
        expect(find.descendant(of: bar, matching: find.text(label)), findsOneWidget);
      }
    });

    testWidgets('timetable shows how many friend requests wait for an answer, from the home summary (no friends list at start)', (
      tester,
    ) async {
      final api = await signedInApi({...courseRoutes(), 'GET /me/home': (o) async => json(homeJson(friendRequests: 2))});
      await bootApp(tester, api);
      final badge = find.byKey(const ValueKey('nav-badge-課表'));
      expect(badge, findsOneWidget);
      expect(tester.widget<UBadge>(badge).count, 2);
      expect(find.byKey(const ValueKey('nav-badge-首頁')), findsNothing);
      expect(api.calls('GET', '/me/friends'), isEmpty);
    });

    testWidgets('no badge on timetable without pending friend requests', (tester) async {
      final api = await signedInApi(courseRoutes());
      await bootApp(tester, api);
      expect(find.byKey(const ValueKey('nav-badge-課表')), findsNothing);
    });

    testWidgets('medium: a navigation rail; large: a drawer', (tester) async {
      final api = await signedInApi(courseRoutes());
      await bootApp(tester, api, size: const Size(800, 900));
      expect(find.byType(URail), findsOneWidget);
      expect(find.byType(UNavBar), findsNothing);
      await tester.pumpWidget(const SizedBox());
      final api2 = await signedInApi(courseRoutes());
      await bootApp(tester, api2, size: const Size(1280, 900));
      expect(find.byType(DesktopSidebar), findsOneWidget);
    });

    testWidgets(
      'large: the user menu (account, language, sign out) sits at the end of the page head\'s line; phones show the avatar alone',
      (tester) async {
        final api = await signedInApi(courseRoutes());
        await bootApp(tester, api, location: '/courses', size: const Size(1280, 900));
        // On the page head's one line, at the end, past the big title and the page's actions.
        final titleText = find.descendant(of: find.byType(UTopBar), matching: find.text('我的課程'));
        final bar = tester.getRect(find.ancestor(of: titleText, matching: find.byType(UTopBar)));
        final title = tester.getRect(titleText);
        final menu = tester.getRect(find.byKey(const ValueKey('user-menu')));
        expect(menu.center.dy, closeTo(bar.top + UTopBar.height / 2, 4));
        expect(menu.center.dy, closeTo(title.center.dy, 12));
        expect(menu.left, greaterThanOrEqualTo(title.right));
        // The page's own actions end left of the menu.
        for (final action in find.descendant(of: find.byType(UTopBar), matching: find.byType(UIconButton)).evaluate()) {
          expect(tester.getRect(find.byWidget(action.widget)).right, lessThanOrEqualTo(menu.left));
        }
        await tester.tap(find.byKey(const ValueKey('user-menu')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('user-menu-account')), findsOneWidget);
        expect(find.byKey(const ValueKey('user-menu-language-en')), findsOneWidget);
        expect(find.byKey(const ValueKey('user-menu-logout')), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
        final api2 = await signedInApi(courseRoutes());
        await bootApp(tester, api2, size: const Size(400, 800));
        expect(find.byKey(const ValueKey('user-menu')), findsNothing);
        expect(find.byKey(const ValueKey('account-button')), findsOneWidget);
      },
    );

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

      // The account opens over the shell; back returns to the same page as it was.
      await tester.tap(find.byKey(const ValueKey('account-button')));
      await tester.pumpAndSettle();
      expect(topPath(c), '/me');
      expect(find.byType(AccountPage), findsOneWidget);
      expect(find.byType(UNavBar), findsNothing);
      await tester.tap(find.byType(UBackButton));
      await tester.pumpAndSettle();
      expect(currentPath(c), '/timetable');

      await tester.tap(find.text('課程'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('課表'));
      await tester.pumpAndSettle();
      // Still on Wednesday (state kept by the StatefulShellRoute branch).
      expect(tester.widget<UChip>(find.byKey(const ValueKey('timetable-day-3'))).selected, isTrue);
    });

    testWidgets('every top-level page ends its head with the account button, a full touch target, on every window size', (tester) async {
      for (final size in [const Size(320, 700), const Size(800, 900), const Size(1280, 900)]) {
        final api = await signedInApi(courseRoutes());
        final c = await bootApp(tester, api, size: size);
        for (final path in ['/home', '/courses', '/questions?tab=sets', '/timetable']) {
          c.read(routerProvider).go(path);
          await tester.pumpAndSettle();
          final button = find.byKey(ValueKey(size.width >= 1200 ? 'user-menu' : 'account-button'));
          expect(button, findsOneWidget, reason: '$path $size');
          final box = tester.getRect(button);
          expect(box.width, greaterThanOrEqualTo(48));
          expect(box.height, greaterThanOrEqualTo(36));
          // Home's first line ends with the page's own column.
          final end = path == '/home' ? tester.getRect(find.byKey(const ValueKey('home-header'))).right : size.width;
          expect(box.right, greaterThan(end - 60), reason: '$path $size');
          expect(tester.takeException(), isNull);
        }
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('signing out from the account page opened by the avatar ends on the sign-in page', (tester) async {
      final api = await signedInApi({...courseRoutes(), 'POST /auth/logout': (o) async => const FakeResponse(204)});
      await bootApp(tester, api, size: const Size(390, 1800));
      await tester.tap(find.byKey(const ValueKey('account-button')));
      await tester.pumpAndSettle();
      // Pages opened from the menu's other rows come back to it too.
      await tester.tap(find.byKey(const ValueKey('account-teacher-faq')));
      await tester.pumpAndSettle();
      expect(find.byType(AccountPage), findsNothing);
      await tester.tap(find.byType(UBackButton));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('account-menu')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('logout')));
      await tester.pumpAndSettle();
      expect(find.byType(LoginPage), findsOneWidget);
    });

    testWidgets('a link to /me goes back to Home; /study opens the review in the questions tab', (tester) async {
      final api = await signedInApi(courseRoutes(), me: meJson(role: 'student'));
      final c = await bootApp(tester, api, location: '/me');
      await tester.tap(find.byType(UBackButton));
      await tester.pumpAndSettle();
      expect(currentPath(c), '/home');
      c.read(routerProvider).go('/study');
      await tester.pumpAndSettle();
      expect(currentPath(c), '/questions?tab=review');
      expect(tester.widget<UNavBar>(find.byType(UNavBar)).selectedIndex, 2);
      expect(find.byKey(const ValueKey('study-page')), findsOneWidget);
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
      // The course's own contents strip (course tabs) under its title; no bottom bar inside a course.
      expect(find.byType(UNavBar), findsNothing);
      expect(find.descendant(of: find.byType(UContents), matching: find.text('即時')), findsOneWidget);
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
  });
}
