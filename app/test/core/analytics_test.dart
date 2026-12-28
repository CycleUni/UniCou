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

  test('recording is allowed on the empty splash screen only', () {
    expect(isSensitivePath('/'), isFalse);
    for (final p in [
      // Course names, teachers, to-do titles, a student number.
      '/home',
      '/timetable',
      '/courses',
      '/courses/',
      '/courses/join',
      '/courses/archived',
      '/login',
      '/consent',
      '/me',
      '/me/account',
      '/courses/:id',
      '/courses/:id/exam/:id',
      '/courses/:id/exams',
      '/courses/:id/live',
      '/courses/:id/roster',
      '/courses/:id/grades',
      '/courses/:id/attendance/check-in',
      '/courses/:id/activities/:id/grading',
      '/@someone',
      '/brand-new-route',
    ]) {
      expect(isSensitivePath(redactPath(p)), isTrue, reason: p);
    }
  });

  test('an address with a query is never recorded: the splash screen carries the page it leads to', () {
    expect(isSensitiveLocation(Uri.parse('/')), isFalse);
    expect(isSensitiveLocation(Uri.parse('/?from=%2Fshared-questions%3Fkey%3Dsecret')), isTrue);
    expect(isSensitiveLocation(Uri.parse('/shared-questions?key=secret')), isTrue);
    expect(isSensitiveLocation(Uri()), isTrue);
  });

  test('the web bridge names the page itself on every hit, and loads Clarity only when recording is allowed', () {
    final js = File('web/analytics.js').readAsStringSync();
    expect(js, contains("gtag('set', { page_location: location.origin + path, page_referrer:"));
    expect(js.indexOf("place('/')"), lessThan(js.indexOf("gtag('config'")));
    expect(js, contains('if (!on) loadClarity();'));
    expect(js, isNot(contains('location.href')));
    expect(js, isNot(contains('location.search')));
  });

  test('the web bridge takes the Google tag from the gateway path when there is one, and the service worker leaves it alone', () {
    final js = File('web/analytics.js').readAsStringSync();
    expect(js, contains("load(gateway || 'https://www.googletagmanager.com/gtag/js?id='"));
    final path = RegExp(r'"GA_GATEWAY_PATH": "(/[a-z0-9]+)/"').firstMatch(File('../api/wrangler.jsonc').readAsStringSync())!.group(1);
    final excluded = File('web/sw.js').readAsLinesSync().singleWhere((l) => l.startsWith('const EXCLUDED'));
    expect(excluded, contains("'$path'"));
  });

  test('the web bridge never calls Clarity identify and exposes the pause switch', () {
    final js = File('web/analytics.js').readAsStringSync();
    expect(js, isNot(contains("'identify'")));
    expect(js, isNot(contains('"identify"')));
    expect(js, contains("'pause'"));
    expect(js, contains("'resume'"));
    expect(js, isNot(contains('user_id')));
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

    testWidgets('every page with content keeps recording paused', (tester) async {
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      boot();
      await tester.pump();
      expect(spy.sensitive.last, isTrue);
      router.go('/courses/0190f0f0-0000-7000-8000-000000000001/exam/0190f0f0-0000-7000-8000-000000000002');
      await tester.pump();
      expect(spy.sensitive.last, isTrue);
      expect(spy.pages.last, '/courses/:id/exam/:id');
      router.go('/timetable');
      await tester.pump();
      expect(spy.sensitive.last, isTrue);
      expect(spy.sensitive, everyElement(isTrue));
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
  final sensitive = <bool>[];
  final pages = <String>[];
  final users = <(bool, String?)>[];
  @override
  void pageView(String path) => pages.add(path);
  @override
  void event(String name, [Map<String, Object?> params = const {}]) {}
  @override
  void setUser({required bool signedIn, String? role}) => users.add((signedIn, role));
  @override
  void setSensitive({required bool sensitive}) => this.sensitive.add(sensitive);
}
