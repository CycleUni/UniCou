import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';

Future<FakeApi> _api() => signedInApi({
  ...activityRoutes(
    role: 'student',
    list: [
      activityRow(status: 'closed'),
      {...activityRow(id: 'e1', title: 'Midterm', status: 'closed'), 'kind': 'exam'},
    ],
  ),
}, me: meJson(id: 's1', role: 'student'));

void main() {
  testWidgets('student: 測驗 is a course tab beside 題目 (exams leave 題目); an exam opens full screen, back returns to 測驗', (tester) async {
    final api = await _api();
    final c = await bootApp(tester, api, location: '/courses/c1/activities', size: const Size(1280, 900));
    expect(find.byKey(const ValueKey('activity-q1')), findsOneWidget);
    expect(find.byKey(const ValueKey('activity-e1')), findsNothing);

    await tester.tap(find.text('測驗').first);
    await tester.pumpAndSettle();
    expect(currentPath(c), '/courses/c1/exams');
    expect(find.byKey(const ValueKey('exams-tab')), findsOneWidget);
    expect(find.byKey(const ValueKey('course-title')), findsOneWidget); // still inside the course frame

    await tester.tap(find.byKey(const ValueKey('exam-row-e1')));
    await tester.pumpAndSettle();
    expect(currentPath(c), '/courses/c1/exam/e1?from=exams');
    expect(find.byKey(const ValueKey('course-title')), findsNothing); // the exam is full screen
    await tester.tap(find.byKey(const ValueKey('exam-back')));
    await pumpFrames(tester); // the course frame's live socket keeps a spinner going
    expect(currentPath(c), '/courses/c1/exams');
  });

  testWidgets('phone: 測驗 is among the course tabs at the top', (tester) async {
    final api = await _api();
    await bootApp(tester, api, location: '/courses/c1/exams');
    expect(find.byKey(const ValueKey('exams-tab')), findsOneWidget);
    expect(find.text('測驗'), findsWidgets);
  });

  testWidgets('staff have no 測驗 tab (they build exams in 題目)', (tester) async {
    final api = await signedInApi({
      ...activityRoutes(list: [activityRow()]),
    });
    await bootApp(tester, api, location: '/courses/c1/activities', size: const Size(1280, 900));
    expect(find.text('測驗'), findsNothing);
  });
}
