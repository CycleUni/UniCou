import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

Map<String, dynamic> student({String? studentNo}) => {...meJson(role: 'student'), 'default_student_no': studentNo};

Future<void> join(WidgetTester tester, {String? studentNo}) async {
  await tester.enterText(find.byKey(const ValueKey('join-code')), 'ABC123');
  if (studentNo != null) await tester.enterText(find.byKey(const ValueKey('join-student-no')), studentNo);
  await tester.pump();
  final button = find.widgetWithText(UButton, '加入');
  await tester.ensureVisible(button);
  await tester.tap(button);
  await pumpFrames(tester);
}

FakeResponse claim() => const FakeResponse(409, {
  'error': {'code': 'courses.errClaimInvitation', 'email_domain': 'school.edu.tw'},
});

void main() {
  testWidgets('the student number is prefilled from the profile and sent with the code', (tester) async {
    Object? sent;
    final api = await signedInApi({
      ...courseRoutes(detail: courseDetail(role: 'student')),
      'POST /courses/join': (o) async {
        sent = bodyOf(o);
        return json({'course_id': 'c1', 'already_member': false}, 201);
      },
    }, me: student(studentNo: 'B001'));
    final c = await bootApp(tester, api, location: '/courses/join');
    expect(find.text('B001'), findsOneWidget);
    await join(tester);
    expect(sent, {'code': 'ABC123', 'student_no': 'B001'});
    expect(currentPath(c), '/courses/c1/live');
  });

  testWidgets('a teacher taking a course is not asked for a student number', (tester) async {
    final api = await signedInApi(courseRoutes());
    await bootApp(tester, api, location: '/courses/join');
    expect(find.byKey(const ValueKey('join-code')), findsOneWidget);
    expect(find.byKey(const ValueKey('join-student-no')), findsNothing);
  });

  testWidgets('a required student number is asked for next to its field', (tester) async {
    final api = await signedInApi({
      'POST /courses/join': (o) async => const FakeResponse(400, {
        'error': {
          'code': 'common.errValidation',
          'fields': {'student_no': 'courses.validation.studentNoRequired'},
        },
      }),
    }, me: student());
    await bootApp(tester, api, location: '/courses/join');
    await join(tester);
    expect(find.text('請輸入學號'), findsOneWidget);
  });

  testWidgets('an unclaimed invitation: check the number first, and go back to fix it', (tester) async {
    final api = await signedInApi({'POST /courses/join': (o) async => claim()}, me: student());
    await bootApp(tester, api, location: '/courses/join');
    await join(tester, studentNo: 'B001');
    expect(find.byKey(const ValueKey('claim-invitation')), findsOneWidget);
    expect(find.textContaining('學號「B001」'), findsOneWidget);
    expect(find.textContaining('@school.edu.tw'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('claim-edit')));
    await tester.pumpAndSettle();
    // Both entries survive, so only the typo needs fixing.
    expect(find.text('ABC123'), findsOneWidget);
    expect(find.text('B001'), findsOneWidget);
  });

  testWidgets('an unclaimed invitation: signing out leads to the sign-in page', (tester) async {
    final api = await signedInApi({
      'POST /courses/join': (o) async => claim(),
      'POST /auth/logout': (o) async => const FakeResponse(204),
    }, me: student());
    final c = await bootApp(tester, api, location: '/courses/join');
    await join(tester, studentNo: 'B001');
    await tester.ensureVisible(find.byKey(const ValueKey('claim-sign-out')));
    await tester.tap(find.byKey(const ValueKey('claim-sign-out')));
    await pumpFrames(tester);
    expect(api.calls('POST', '/auth/logout'), hasLength(1));
    expect(currentPath(c), startsWith('/login'));
  });

  testWidgets('320 px at 200% text: the form and the claim guidance fit', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final api = await signedInApi({'POST /courses/join': (o) async => claim()}, me: student());
    await bootApp(tester, api, location: '/courses/join', size: const Size(320, 640));
    expect(tester.takeException(), isNull);
    await join(tester, studentNo: 'B001');
    expect(find.byKey(const ValueKey('claim-invitation')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('claim-sign-out')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
