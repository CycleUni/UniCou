import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

void main() {
  testWidgets('student phone: 作業 and 討論 carry counts; opening 討論 clears its count', (tester) async {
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
    expect(find.byKey(const ValueKey('nav-badge-測驗')), findsNothing); // no exam running

    await tester.tap(find.text('討論').first);
    await pumpFrames(tester);
    expect(api.calls('PUT', '/courses/c1/discussions/seen'), hasLength(1));
    expect(find.byKey(const ValueKey('nav-badge-討論')), findsNothing);
    expect(find.byKey(const ValueKey('nav-badge-作業')), findsOneWidget);
  });
}
