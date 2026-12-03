import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

void main() {
  testWidgets('student types a code (upper-cased) and lands in the course', (tester) async {
    final api = await signedInApi({
      ...courseRoutes(detail: courseDetail(role: 'student')),
      'POST /courses/join': (o) async {
        expect(bodyOf(o), {'code': 'ABC123'});
        return json({'course_id': 'c1', 'already_member': false}, 201);
      },
    }, me: meJson(role: 'student'));
    final c = await bootApp(tester, api, location: '/courses/join');
    final button = find.widgetWithText(UButton, '加入');
    expect(tester.widget<UButton>(button).onPressed, isNull);
    await tester.enterText(find.byKey(const ValueKey('join-code')), 'abc123');
    await tester.pump();
    await tester.tap(button);
    await pumpFrames(tester);
    expect(currentPath(c), '/courses/c1/live');
  });

  testWidgets('wrong code shows the translated error', (tester) async {
    final api = await signedInApi({
      'POST /courses/join': (o) async => FakeResponse.error(404, 'courses.errJoinCodeInvalid'),
    }, me: meJson(role: 'student'));
    await bootApp(tester, api, location: '/courses/join');
    await tester.enterText(find.byKey(const ValueKey('join-code')), 'ZZZ999');
    await tester.pump();
    await tester.tap(find.widgetWithText(UButton, '加入'));
    await tester.pumpAndSettle();
    expect(find.text('加課碼錯誤或已停用'), findsOneWidget);
  });

  testWidgets('global ta and teachers are kept off the join page (C-AUTH-03)', (tester) async {
    final api = await signedInApi(courseRoutes(), me: meJson(role: 'ta'));
    final c = await bootApp(tester, api, location: '/courses/join');
    expect(currentPath(c), '/courses');
  });
}
