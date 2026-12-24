import 'package:flutter_test/flutter_test.dart';

import '../helpers/course_fixtures.dart';
import '../helpers/fake_api.dart';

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
}
