import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';

void main() {
  testWidgets('student 題目 tab: exams are not in it; the 測驗 row opens the exam list', (tester) async {
    final api = await signedInApi({
      ...activityRoutes(
        role: 'student',
        list: [
          activityRow(status: 'closed'),
          {...activityRow(id: 'e1', title: 'Midterm', status: 'closed'), 'kind': 'exam'},
        ],
      ),
    }, me: meJson(id: 's1', role: 'student'));
    final c = await bootApp(tester, api, location: '/courses/c1/activities');
    expect(find.byKey(const ValueKey('activity-q1')), findsOneWidget);
    expect(find.byKey(const ValueKey('activity-e1')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('student-exams-entry')));
    await tester.pumpAndSettle();
    expect(currentPath(c), '/courses/c1/exams');
    expect(find.byKey(const ValueKey('exams-page')), findsOneWidget);
  });
}
