import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/core/auth/auth_state.dart';
import 'package:unicou_app/core/auth/session.dart';
import 'package:unicou_app/core/routing/router.dart';
import 'package:unicou_app/core/time/clock.dart';
import 'package:unicou_app/features/courses/courses_repository.dart';
import 'package:unicou_app/features/home/home_repository.dart';

import '../helpers/course_fixtures.dart';
import '../helpers/fake_api.dart';

class _Account extends AuthController {
  @override
  AuthState build() => as('u1');
  static AuthState as(String id) => SignedIn(userId: id, role: GlobalRole.teacher, displayName: id);
  void become(AuthState next) => state = next;
}

/// Requests a page makes on opening: each one is a Worker invocation, so these counts are pinned.
void main() {
  for (final loc in ['/login', '/home', '/courses', '/timetable', '/me', '/courses/c1/activities']) {
    testWidgets('GET /status is asked once on $loc', (tester) async {
      final api = loc == '/login'
          ? FakeApi({})
          : await signedInApi({
              ...courseRoutes(list: [courseSummary('c1', 'x')]),
            });
      await bootApp(tester, api, location: loc);
      await tester.pumpAndSettle(const Duration(seconds: 1));
      expect(api.requests.where((r) => r.path == '/status').length, 1);
    });
  }

  testWidgets('Home asks for the study card inside /me/home, not on its own', (tester) async {
    final api = await signedInApi(courseRoutes());
    await bootApp(tester, api, location: '/home');
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(api.requests.where((r) => r.path.startsWith('/me/review') || r.path.startsWith('/me/study')), isEmpty);
  });

  testWidgets('the timetable asks for friends inside /me/timetable, once', (tester) async {
    final api = await signedInApi({
      ...courseRoutes(list: [courseSummary('c1', 'x')]),
      'GET /me/timetable': (o) async => json({
        'entries': <Object>[],
        'friends': {
          'friends': [
            {'user_id': 'u2', 'display_name': 'Amy'},
          ],
          'incoming': <Object>[],
          'outgoing': <Object>[],
          'incoming_count': 0,
        },
      }),
    });
    await bootApp(tester, api, location: '/timetable');
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(api.requests.where((r) => r.path == '/me/friends'), isEmpty);
    expect(api.requests.where((r) => r.path == '/me/timetable').length, 1);
    expect(find.text('Amy'), findsWidgets);
  });

  // The notice about an AI tool's changes: one request for the person's own things, one per course opened, however many pages look.
  testWidgets('GET /ai-changes is asked once for the person, on the pages that tell about it', (tester) async {
    final api = await signedInApi(courseRoutes(list: [courseSummary('c1', 'x')]));
    await bootApp(tester, api, location: '/home');
    expect(api.calls('GET', '/ai-changes'), isEmpty);
    await bootApp(tester, api, location: '/timetable');
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(api.calls('GET', '/ai-changes').single.queryParameters, isEmpty);
  });

  testWidgets('GET /ai-changes is asked once for a course', (tester) async {
    final api = await signedInApi(courseRoutes(list: [courseSummary('c1', 'x')]));
    await bootApp(tester, api, location: '/courses/c1/activities');
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(api.calls('GET', '/ai-changes').single.queryParameters, {'course_id': 'c1'});
  });

  // `site_notice` of GET /me (or of the refresh a native start begins with) is what GET /status would say.
  group('a signed-in start and GET /status', () {
    const notice = {'id': 'n9', 'level': 'info', 'message_zh': '今晚維護', 'message_en': '', 'published_at': 1, 'ends_at': null};
    const banner = ValueKey('site-notice');

    Future<FakeApi> start(WidgetTester tester, Map<String, dynamic> me) async {
      final api = await signedInApi({
        ...courseRoutes(),
        'GET /me': (o) async => json(me),
        'GET /status': (o) async => json({'status': 'ok', 'notice': null}),
      });
      await bootApp(tester, api, location: '/home');
      await tester.pumpAndSettle(const Duration(seconds: 1));
      return api;
    }

    testWidgets('the account says the notice: it shows, nothing is asked', (tester) async {
      final api = await start(tester, {...meJson(), 'site_notice': notice});
      expect(find.byKey(banner), findsOneWidget);
      expect(find.text('今晚維護'), findsOneWidget);
      expect(api.calls('GET', '/status'), isEmpty);
    });

    testWidgets('the account says there is none: nothing is asked', (tester) async {
      final api = await start(tester, {...meJson(), 'site_notice': null});
      expect(find.byKey(banner), findsNothing);
      expect(api.calls('GET', '/status'), isEmpty);
    });

    testWidgets('PATCH /me without the key does not clear it', (tester) async {
      final api = await start(tester, {...meJson(), 'site_notice': notice});
      api.routes['PATCH /me'] = (o) async => json(meJson(name: '新名字'));
      final c = ProviderScope.containerOf(tester.element(find.byKey(banner)));
      final saved = c.read(sessionProvider).updateMe(displayName: '新名字');
      await tester.pumpAndSettle();
      await saved;
      expect(find.byKey(banner), findsOneWidget);
      expect(api.calls('GET', '/status'), isEmpty);
    });

    testWidgets('GET /me fails: the notice is asked for and shows on the error page', (tester) async {
      final api = await signedInApi({
        'GET /me': (o) async => FakeResponse.error(500, 'common.errInternal'),
        'GET /status': (o) async => json({'status': 'degraded', 'notice': notice}),
      });
      await bootApp(tester, api, location: '/home');
      await tester.pumpAndSettle(const Duration(seconds: 1));
      expect(api.calls('GET', '/status').length, 1);
      expect(find.byKey(banner), findsOneWidget);
    });
  });

  group('the course list inside /me/home?courses=1', () {
    Future<(FakeApi, ProviderContainer)> home(WidgetTester tester, {List<Object>? brought, DateTime Function()? clock}) async {
      final api = await signedInApi({
        ...courseRoutes(list: [courseSummary('c1', '清單的課')]),
        'GET /me/home': (o) async => json({
          ...homeJson(),
          if (brought != null && o.queryParameters['courses'] == '1') 'courses': {'results': brought},
        }),
      });
      final c = await bootApp(tester, api, location: '/home', extra: [if (clock != null) clockProvider.overrideWithValue(clock)]);
      await tester.pumpAndSettle(const Duration(seconds: 1));
      expect(api.calls('GET', '/me/home').single.queryParameters, {'courses': '1'});
      return (api, c);
    }

    testWidgets('the courses page asks for nothing; a change of a course reads the list', (tester) async {
      final (api, c) = await home(tester, brought: [courseSummary('c1', '帶來的課')]);
      c.read(routerProvider).go('/courses');
      await tester.pumpAndSettle(const Duration(seconds: 1));
      expect(find.text('帶來的課'), findsOneWidget);
      expect(api.calls('GET', '/courses'), isEmpty);

      c
        ..invalidate(coursesProvider)
        ..invalidate(homeProvider);
      await tester.pumpAndSettle(const Duration(seconds: 1));
      expect(find.text('清單的課'), findsOneWidget);
      expect(api.calls('GET', '/courses').length, 1);
      expect(api.calls('GET', '/me/home').last.queryParameters, isEmpty);
    });

    testWidgets('a course joined before the list was ever shown is in it', (tester) async {
      final (api, c) = await home(tester, brought: const []);
      c.invalidate(coursesProvider);
      c.read(routerProvider).go('/courses');
      await tester.pumpAndSettle(const Duration(seconds: 1));
      expect(find.text('清單的課'), findsOneWidget);
      expect(api.calls('GET', '/courses').length, 1);
    });

    testWidgets('a course joined while Home is still on its way is in it', (tester) async {
      final coming = Completer<void>();
      final api = await signedInApi({
        ...courseRoutes(list: [courseSummary('c1', '清單的課')]),
        'GET /me/home': (o) async {
          await coming.future;
          return json({
            ...homeJson(),
            'courses': {'results': <Object>[]},
          });
        },
      });
      final c = await bootApp(tester, api, location: '/home');
      await tester.pump(const Duration(seconds: 1));
      c.invalidate(coursesProvider);
      coming.complete();
      await tester.pumpAndSettle(const Duration(seconds: 1));
      c.read(routerProvider).go('/courses');
      await tester.pumpAndSettle(const Duration(seconds: 1));
      expect(find.text('清單的課'), findsOneWidget);
      expect(api.calls('GET', '/courses').length, 1);
      await tester.pumpAndSettle(); // what the last frame asked for
    });

    testWidgets('Home could not be read: the courses page asks for the list itself', (tester) async {
      final api = await signedInApi({
        ...courseRoutes(list: [courseSummary('c1', '清單的課')]),
        'GET /me/home': (o) async => FakeResponse.error(500, 'common.errInternal'),
      });
      final c = await bootApp(tester, api, location: '/home');
      await tester.pumpAndSettle(const Duration(seconds: 1));
      expect(api.calls('GET', '/courses'), isEmpty);
      c.read(routerProvider).go('/courses');
      await tester.pumpAndSettle(const Duration(seconds: 1));
      expect(find.text('清單的課'), findsOneWidget);
      await tester.pumpAndSettle(); // what the last frame asked for
    });

    testWidgets('first looked at much later, the list is read again', (tester) async {
      var now = DateTime.now();
      final (api, c) = await home(tester, brought: [courseSummary('c1', '帶來的課')], clock: () => now);
      now = now.add(const Duration(minutes: 5));
      c.read(routerProvider).go('/courses');
      await tester.pumpAndSettle(const Duration(seconds: 1));
      expect(find.text('清單的課'), findsOneWidget);
      expect(api.calls('GET', '/courses').length, 1);
    });

    testWidgets('an older server: the list is asked for when it is shown, not before', (tester) async {
      final (api, c) = await home(tester);
      expect(api.calls('GET', '/courses'), isEmpty);
      c.read(routerProvider).go('/courses');
      await tester.pumpAndSettle(const Duration(seconds: 1));
      expect(find.text('清單的課'), findsOneWidget);
      expect(api.calls('GET', '/courses').length, 1);
      await tester.pumpAndSettle(); // what the last frame asked for
    });
  });

  test('a course is read again for another account, and not for signing out', () async {
    final api = await signedInApi(courseRoutes(list: [courseSummary('c1', 'x')]));
    final c = ProviderContainer(overrides: [...api.overrides(), authStateProvider.overrideWith(_Account.new)]);
    addTearDown(c.dispose);
    final account = c.read(authStateProvider.notifier) as _Account;
    int reads() => api.calls('GET', '/courses/c1').length;
    Future<int> after(AuthState next) async {
      account.become(next);
      await c.read(courseProvider('c1').future);
      return reads();
    }

    c.listen(courseProvider('c1'), (_, _) {});
    await c.read(courseProvider('c1').future);
    expect(reads(), 1);
    expect(await after(const SignedOut()), 1);
    expect(await after(_Account.as('u1')), 1);
    expect(await after(_Account.as('u2')), 2);
  });
}
