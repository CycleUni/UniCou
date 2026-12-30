import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/analytics/analytics.dart';
import 'package:unicou_app/core/analytics/analytics_tracking.dart';
import 'package:unicou_app/core/auth/auth_state.dart';
import 'package:unicou_app/core/routing/router.dart';

void main() {
  test('paths lose query, fragment and ids before they reach analytics', () {
    expect(redactPath('/login#token=secret'), '/login');
    expect(redactPath('/login?token=abc'), '/login');
    expect(redactPath('/courses/0190f0f0-0000-7000-8000-000000000001/live'), '/courses/:id/live');
    expect(redactPath('/join/AB12CD'), '/join/:code');
    expect(redactPath(''), '/');
    expect(redactPath('/@wang.xiaoming'), '/@:username');
    expect(redactPath('/%40wang?x=1'), '/@:username');
    expect(redactPath('/shared-questions?key=secret'), '/shared-questions');
  });

  test('successful API calls map to GA4 events', () {
    expect(eventFor('POST', '/auth/login', 200)?.name, 'login');
    expect(eventFor('POST', '/auth/google', 201)?.name, 'sign_up');
    expect(eventFor('POST', '/auth/google', 201)?.params, {'method': 'google'});
    expect(eventFor('POST', '/auth/google', 200)?.name, 'login');
    expect(eventFor('POST', '/api/v1/courses/join', 200)?.name, 'join_course');
    expect(eventFor('POST', '/attendance/x/check-in', 200)?.name, 'check_in');
    expect(eventFor('POST', '/activities/x/responses', 201)?.name, 'submit_answer');
    expect(eventFor('POST', '/assignments/x/submission', 200)?.name, 'submit_assignment');
    expect(eventFor('POST', '/auth/login', 401), isNull);
    expect(eventFor('GET', '/courses/join', 200), isNull);
  });

  test('the web bridge names the page itself on every hit', () {
    final js = File('web/analytics.js').readAsStringSync();
    expect(js, contains("gtag('set', { page_location: location.origin + path, page_referrer:"));
    // Both before 'js': the tag sends a page view of the full address as soon as that command starts it.
    final start = js.indexOf("gtag('js'");
    expect(start, greaterThan(0));
    expect(js.indexOf("gtag('set', { send_page_view: false })"), inInclusiveRange(0, start));
    expect(js.indexOf("place('/')"), inInclusiveRange(0, start));
    expect(start, lessThan(js.indexOf("gtag('config'")));
    expect(js, isNot(contains('location.href')));
    expect(js, isNot(contains('location.search')));
  });

  // A tag gateway on this origin would get the sign-in cookie with every hit (docs/security-privacy.md).
  test('the Google tag comes from Google, never from a path of this origin', () {
    final js = File('web/analytics.js').readAsStringSync();
    expect(js, contains("s.src = 'https://www.googletagmanager.com/gtag/js?id='"));
    expect(js, isNot(contains('transport_url')));
    expect(js, isNot(contains('server_container_url')));
    expect(File('../api/wrangler.jsonc').readAsStringSync(), isNot(contains('GA_GATEWAY_PATH')));
  });

  test('the web bridge sends no user id', () {
    expect(File('web/analytics.js').readAsStringSync(), isNot(contains('user_id')));
  });

  group('tracking', () {
    late _Spy spy;
    late GoRouter router;

    setUp(() {
      spy = _Spy();
      router = GoRouter(
        initialLocation: '/home',
        routes: [GoRoute(path: '/:rest(.*)', builder: (_, _) => const SizedBox())],
      );
    });

    ProviderContainer boot() {
      final c = ProviderContainer(overrides: [analyticsProvider.overrideWithValue(spy), routerProvider.overrideWithValue(router)]);
      addTearDown(c.dispose);
      c.read(analyticsTrackingProvider);
      return c;
    }

    testWidgets('a route change is a page view of the redacted path', (tester) async {
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      boot();
      await tester.pump();
      router.go('/courses/0190f0f0-0000-7000-8000-000000000001/exam/0190f0f0-0000-7000-8000-000000000002');
      await tester.pump();
      router.go('/timetable');
      await tester.pump();
      expect(spy.pages, ['/courses/:id/exam/:id', '/timetable']);
    });

    testWidgets('sign-in reports the role to analytics, never the user id', (tester) async {
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      final c = boot();
      c.read(authStateProvider.notifier).set(const SignedIn(userId: 'u1', role: GlobalRole.teacher, displayName: 'T'));
      await tester.pump();
      expect(spy.users, [(true, 'teacher')]);
    });
  });
}

class _Spy implements Analytics {
  final pages = <String>[];
  final users = <(bool, String?)>[];
  @override
  void pageView(String path) => pages.add(path);
  @override
  void event(String name, [Map<String, Object?> params = const {}]) {}
  @override
  void setUser({required bool signedIn, String? role}) => users.add((signedIn, role));
}
