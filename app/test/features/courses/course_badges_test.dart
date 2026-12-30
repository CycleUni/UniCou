import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:unicou_app/core/errors/app_error.dart';
import 'package:unicou_app/features/courses/course_badges.dart';
import 'package:unicou_app/features/courses/courses_repository.dart' show startOfToday;
import 'package:unicou_app/shared/ui/ui.dart';
import 'package:unicou_app/shared/widgets/error_view.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/attendance_fixtures.dart';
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

  testWidgets('staff: news and discussion counts both on the group and each on the strip; only the discussions read theirs', (
    tester,
  ) async {
    final api = await signedInApi({
      ...courseRoutes(),
      'GET /courses/c1/badges': (o) async => json({'announcements': 2, 'assignments': null, 'discussions': 3}),
      'GET /courses/c1/announcements': (o) async => json({'results': <Object>[], 'next_cursor': null, 'unread_count': 2}),
      'GET /courses/c1/discussions': (o) async => json({'results': <Object>[], 'next_cursor': null}),
      'PUT /courses/c1/discussions/seen': (o) async => const FakeResponse(204, null),
    });
    await bootApp(tester, api, location: '/courses/c1/settings', settle: false);
    await pumpFrames(tester);
    int? count(Finder at, String label) {
      final f = find.descendant(of: at, matching: find.byKey(ValueKey('nav-badge-$label')));
      return f.evaluate().isEmpty ? null : tester.widget<UBadge>(f).count;
    }

    // The group and its first page share a name.
    int? group() => count(find.byKey(const ValueKey('nav-公告')), '公告');
    int? entry(String label) => count(find.byKey(ValueKey('strip-$label')), label);

    expect(group(), 5);
    await tester.tap(find.byKey(const ValueKey('nav-公告')));
    await pumpFrames(tester);
    expect([group(), entry('公告'), entry('討論')], [5, 2, 3]);
    expect(api.calls('PUT', '/courses/c1/discussions/seen'), isEmpty);

    await tester.tap(find.byKey(const ValueKey('strip-討論')));
    await pumpFrames(tester);
    expect(api.calls('PUT', '/courses/c1/discussions/seen'), hasLength(1));
    expect([group(), entry('公告'), entry('討論')], [2, 2, null]);
  });

  testWidgets('staff: in class has a dot while attendance or a question is open and the teacher is elsewhere', (tester) async {
    for (final (what, on, activities, attendance) in [
      ('a question', true, [liveActivity()], <Map<String, Object?>>[]),
      ('attendance', true, <Map<String, dynamic>>[], [liveSheet()]),
      ('a closed question', false, [liveActivity(phase: 'closed')], <Map<String, Object?>>[]),
      ('an exam', false, [liveActivity(kind: 'exam')], <Map<String, Object?>>[]),
    ]) {
      final api = await signedInApi(courseRoutes());
      await bootApp(tester, api, location: '/courses/c1/settings', settle: false);
      await connectLive(tester, api, activities: activities, attendance: attendance);
      await pumpFrames(tester);
      final dot = find.byKey(const ValueKey('nav-dot-上課'));
      expect(dot, on ? findsOneWidget : findsNothing, reason: what);
      await tester.tap(find.byKey(const ValueKey('nav-上課')));
      await pumpFrames(tester);
      expect(dot, findsNothing, reason: '$what, on 上課 itself');
      await tester.pumpWidget(const SizedBox());
    }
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
