import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:unicou_app/core/errors/app_error.dart';
import 'package:unicou_app/features/courses/course_badges.dart';
import 'package:unicou_app/features/courses/courses_repository.dart' show startOfToday;
import 'package:unicou_app/shared/ui/ui.dart';
import 'package:unicou_app/shared/widgets/error_view.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../../helpers/pump.dart';

void main() {
  testWidgets('student phone: assignments and discussions carry counts; opening discussions clears its count', (tester) async {
    var discussions = 3;
    final api = await signedInApi({
      ...courseRoutes(detail: courseDetail(role: 'student')),
      'GET /courses/c1/badges': (o) async => json({'announcements': 0, 'assignments': 2, 'discussions': discussions}),
      'PUT /courses/c1/discussions/seen': (o) async {
        discussions = 0;
        return FakeResponse(204, null);
      },
      'GET /courses/c1/discussions': (o) async => json({'results': <Object>[], 'next_cursor': null}),
    }, me: meJson(id: 's1', role: 'student'));
    await bootApp(tester, api, location: '/courses/c1/live', settle: false);
    await pumpFrames(tester);
    expect(find.byKey(const ValueKey('nav-badge-作業')), findsOneWidget);
    expect(find.byKey(const ValueKey('nav-badge-討論')), findsOneWidget);
    expect(find.byKey(const ValueKey('nav-badge-考試')), findsNothing); // no exam running

    await tester.tap(find.text('討論').first);
    await pumpFrames(tester);
    expect(api.calls('PUT', '/courses/c1/discussions/seen'), hasLength(1));
    expect(find.byKey(const ValueKey('nav-badge-討論')), findsNothing);
    expect(find.byKey(const ValueKey('nav-badge-作業')), findsOneWidget);
  });

  testWidgets('opening a course is one request: its counts and socket ticket come with it', (tester) async {
    final api = await signedInApi({
      ...courseRoutes(),
      'GET /courses/c1': (o) async => json({
        ...courseDetail(role: 'student'),
        if (o.queryParameters['open'] == 'true') ...{
          'badges': {'announcements': 2, 'assignments': 1, 'discussions': 0, 'invites_expiring': null},
          'live_ticket': {
            'ticket': 'opened',
            'expires_in': 60,
            'protocols': ['unicou.v1', 'ticket.opened'],
          },
        },
      }),
      'GET /courses/c1/badges': (o) async => json({'announcements': 2, 'assignments': 1, 'discussions': 0}),
      'GET /courses/c1/discussions': (o) async => json({'results': <Object>[], 'next_cursor': null}),
    }, me: meJson(id: 's1', role: 'student'));
    final c = await bootApp(tester, api, location: '/courses/c1/live', settle: false);
    await pumpFrames(tester);
    expect(api.calls('GET', '/courses/c1').single.queryParameters, {'open': 'true', 'exams_since': startOfToday()});
    expect(find.byKey(const ValueKey('nav-badge-公告')), findsOneWidget);
    expect(find.byKey(const ValueKey('nav-badge-作業')), findsOneWidget);
    expect(api.calls('GET', '/courses/c1/badges'), isEmpty);
    expect(api.calls('GET', '/courses/c1/announcements'), isEmpty);
    expect(api.calls('POST', '/courses/c1/live/ticket'), isEmpty);
    final course = api.live.connections.where((c) => c.uri.path.endsWith('/courses/c1/live/ws'));
    expect(course.single.protocols, ['unicou.v1', 'ticket.opened']);

    // A quick tab switch skips a redundant fetch while fresh, then refreshes once stale.
    await tester.tap(find.text('討論').first);
    await pumpFrames(tester);
    expect(api.calls('GET', '/courses/c1/badges'), isEmpty);
    unawaited(c.read(courseBadgesProvider('c1').notifier).refreshIfStale(Duration.zero));
    await pumpFrames(tester);
    expect(api.calls('GET', '/courses/c1/badges'), hasLength(1));
  });

  testWidgets('counts above 9 read 9+', (tester) async {
    await pumpApp(tester, const UBadge(count: 12, inline: true, child: Text('討論')));
    expect(find.text('9+'), findsOneWidget);
    await pumpApp(tester, const UBadge(count: 7, inline: true, child: Text('討論')));
    expect(find.text('7'), findsOneWidget);
  });

  testWidgets('an error page that is not a signed-out state offers "go to sign in", not only retry', (tester) async {
    await pumpApp(
      tester,
      ErrorView(
        error: const AppError(code: 'common.errUnauthorized', status: 401),
        onRetry: () {},
      ),
    );
    expect(find.byKey(const ValueKey('error-sign-in')), findsOneWidget);
    expect(find.text('重試'), findsNothing);
  });

  testWidgets('the digit sits in the middle of its circle', (tester) async {
    await pumpApp(tester, const Center(child: UBadge(count: 3, inline: true, child: Text('作業'))));
    final digit = tester.getRect(find.text('3'));
    final pill = tester.getRect(find.ancestor(of: find.text('3'), matching: find.byType(Container)).first);
    expect(pill.size, const Size(16, 16));
    expect((digit.center.dx - pill.center.dx).abs(), lessThan(0.6));
    expect((digit.center.dy - pill.center.dy).abs(), lessThan(0.6));
  });
}
