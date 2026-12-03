import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

void main() {
  testWidgets('no courses: pulling the empty state down reloads the list', (tester) async {
    final api = await signedInApi(courseRoutes());
    await bootApp(tester, api, location: '/courses');
    expect(find.byKey(const ValueKey('courses-empty')), findsOneWidget);
    final before = api.calls('GET', '/courses').length;
    await tester.fling(find.byKey(const ValueKey('courses-empty')), const Offset(0, 400), 1000);
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/courses').length, before + 1);
  });

  testWidgets('a course without students shows the invite banner; it opens the join code sheet', (tester) async {
    final api = await signedInApi({
      ...courseRoutes(detail: {...courseDetail(), 'student_count': 0}),
      ...liveTicketRoutes(),
    });
    await bootApp(tester, api, location: '/courses/c1/announcements', size: const Size(1280, 1600));
    expect(find.byKey(const ValueKey('empty-course-banner')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('empty-course-invite')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('invite-students-sheet')), findsOneWidget);
    expect(find.byKey(const ValueKey('present-join-code')), findsOneWidget);
  });

  testWidgets('with students: no banner, but the title bar still offers inviting', (tester) async {
    final api = await signedInApi({
      ...courseRoutes(detail: {...courseDetail(), 'student_count': 12}),
      ...liveTicketRoutes(),
    });
    await bootApp(tester, api, location: '/courses/c1/announcements', size: const Size(1280, 1600));
    expect(find.byKey(const ValueKey('empty-course-banner')), findsNothing);
    expect(find.byKey(const ValueKey('invite-students')), findsOneWidget);
  });
}
