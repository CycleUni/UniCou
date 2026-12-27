import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/routing/router.dart';
import 'package:unicou_app/core/time/clock.dart';
import 'package:unicou_app/features/home/home_live.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

void _resumeApp(WidgetTester tester) {
  for (final s in [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(s);
  }
}

void main() {
  testWidgets('re-reads when shown again after app resume if last read is older than 1 minute', (tester) async {
    var now = DateTime.utc(2026, 12, 1, 10, 0);
    var courses = [courseSummary('c1', '舊課程')];
    final api = await signedInApi({
      ...courseRoutes(),
      'GET /courses': (o) async => json({'results': courses}),
    });

    final c = await bootApp(
      tester,
      api,
      location: '/courses',
      size: const Size(390, 844),
      extra: [clockProvider.overrideWithValue(() => now)],
    );
    expect(find.text('舊課程'), findsOneWidget);
    expect(api.calls('GET', '/courses'), hasLength(1));

    // Leave the list for Home; create a course elsewhere; resume after > 1 minute.
    c.read(routerProvider).go('/home');
    await tester.pumpAndSettle();
    courses = [courseSummary('c1', '舊課程'), courseSummary('c2', '電腦新開的課')];
    now = now.add(const Duration(minutes: 2));
    _resumeApp(tester);
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/courses'), hasLength(1), reason: 'covered course list waits to be seen');

    // Showing the course list again triggers one re-read and shows the new course.
    c.read(routerProvider).go('/courses');
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/courses'), hasLength(2));
    expect(find.text('電腦新開的課'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('re-reads when shown again after Home socket reconnect if last read is older than 1 minute', (tester) async {
    var now = DateTime.utc(2026, 12, 1, 10, 0);
    var courses = [courseSummary('c1', '舊課程')];
    final api = await signedInApi({
      ...courseRoutes(),
      'GET /courses': (o) async => json({'results': courses}),
      'POST /me/live/ticket': (o) async => json({
        'ticket': 't',
        'expires_in': 60,
        'protocols': ['unicou.v1', 'ticket.t'],
      }),
    });

    final c = await bootApp(
      tester,
      api,
      location: '/courses',
      size: const Size(390, 844),
      extra: [clockProvider.overrideWithValue(() => now)],
    );
    await tester.pump();
    final homeConn = api.live.connections.lastWhere((x) => x.uri.path.contains('/me/live/ws'));
    homeConn.open();
    await tester.pump();
    homeConn.push('snapshot');
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/courses'), hasLength(1));

    // Cover the list with a course page, then reconnect the Home socket after > 1 minute.
    c.read(routerProvider).go('/courses/c1/live');
    await pumpFrames(tester);
    courses = [courseSummary('c1', '舊課程'), courseSummary('c2', '重連後出現的課')];
    now = now.add(const Duration(minutes: 2));
    homeConn.push('snapshot');
    await tester.pump(homeNudgeDebounce + homeNudgeSpread + const Duration(milliseconds: 5));
    await pumpFrames(tester);
    expect(api.calls('GET', '/courses'), hasLength(1), reason: 'no request while covered by a course page');

    // Returning to the list reads it once.
    c.read(routerProvider).go('/courses');
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/courses'), hasLength(2));
    expect(find.text('重連後出現的課'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('re-reads on app resume while already on the course list if older than 1 minute', (tester) async {
    var now = DateTime.utc(2026, 12, 1, 10, 0);
    var courses = [courseSummary('c1', '舊課程')];
    final api = await signedInApi({
      ...courseRoutes(),
      'GET /courses': (o) async => json({'results': courses}),
    });

    await bootApp(tester, api, location: '/courses', size: const Size(390, 844), extra: [clockProvider.overrideWithValue(() => now)]);
    expect(api.calls('GET', '/courses'), hasLength(1));

    courses = [courseSummary('c1', '舊課程'), courseSummary('c2', '前景恢復的課')];
    now = now.add(const Duration(minutes: 2));
    _resumeApp(tester);
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/courses'), hasLength(2));
    expect(find.text('前景恢復的課'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('does not add a request within 1 minute or on plain tab switches', (tester) async {
    var now = DateTime.utc(2026, 12, 1, 10, 0);
    final api = await signedInApi({
      ...courseRoutes(list: [courseSummary('c1', '舊課程')]),
    });

    final c = await bootApp(
      tester,
      api,
      location: '/courses',
      size: const Size(390, 844),
      extra: [clockProvider.overrideWithValue(() => now)],
    );
    expect(api.calls('GET', '/courses'), hasLength(1));

    // Resume within 1 minute while on the list: no request.
    now = now.add(const Duration(seconds: 30));
    _resumeApp(tester);
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/courses'), hasLength(1));

    // Resume while away and return within 1 minute (exact 1 minute boundary): no request.
    c.read(routerProvider).go('/home');
    await tester.pumpAndSettle();
    now = now.add(const Duration(seconds: 30));
    _resumeApp(tester);
    await tester.pumpAndSettle();
    c.read(routerProvider).go('/courses');
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/courses'), hasLength(1));

    // Plain tab switch much later without a resume or reconnect: no request.
    c.read(routerProvider).go('/home');
    await tester.pumpAndSettle();
    now = now.add(const Duration(minutes: 10));
    c.read(routerProvider).go('/courses');
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/courses'), hasLength(1));

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });
}
