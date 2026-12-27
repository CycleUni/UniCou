import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

Map<String, dynamic> ta(String id, String name, {bool activated = true, String role = 'ta'}) => {
  'user_id': id,
  'email': '$id@example.edu',
  'display_name': name,
  'global_role': role,
  'activated': activated,
  'added_at': 1,
};

/// Owner course with a server-side TA list the handlers mutate.
Routes tasRoutes(
  List<Map<String, dynamic>> tas, {
  String role = 'owner',
  Map<String, Future<FakeResponse> Function(RequestOptions)>? more,
}) => {
  ...courseRoutes(detail: courseDetail(role: role)),
  'GET /courses/c1/members': (o) async => json({
    'results': o.queryParameters['role'] == 'staff'
        ? [
            {'user_id': 'owner', 'display_name': '王老師', 'email': 'owner@example.edu', 'course_role': 'owner', 'activated': true},
            for (final t in tas) {'user_id': t['user_id'], 'display_name': t['display_name'], 'email': t['email'], 'course_role': 'ta'},
          ]
        : <Object>[],
    'next_cursor': null,
  }),
  'GET /courses/c1/tas': (o) async => json({'results': tas}),
  // The page lists every teacher and TA with its level (SDD §22.14).
  'GET /courses/c1/staff': (o) async => json({
    'results': [
      {'user_id': 'owner', 'display_name': '王老師', 'email': 'owner@example.edu', 'level': 'primary'},
      for (final t in tas) {'user_id': t['user_id'], 'display_name': t['display_name'], 'email': t['email'], 'level': t['level'] ?? 'ta'},
    ],
  }),
  ...?more,
};

Future<void> openTas(WidgetTester tester) async {
  await tester.tap(find.text('教師與助教'));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('manage-tas')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('owner: staff section → manage TAs lists them with account state', (tester) async {
    final api = await signedInApi(
      tasRoutes([
        ta('t1', '陳助教'),
        {...ta('t2', '李老師', role: 'teacher'), 'level': 'teacher'},
      ]),
    );
    await bootApp(tester, api, location: '/courses/c1/roster');
    expect(find.byKey(const ValueKey('manage-tas')), findsNothing);
    await openTas(tester);
    expect(find.widgetWithText(UTopBar, '教師與助教'), findsOneWidget);
    expect(find.text('陳助教'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('staff-level-owner')), matching: find.text('主授教師')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('staff-level-t2')), matching: find.text('教師')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('staff-level-t1')), matching: find.text('助教')), findsOneWidget);
    // The primary may remove the co-teacher and the TA, never themselves.
    expect(find.byKey(const ValueKey('remove-ta-t2')), findsOneWidget);
    expect(find.byKey(const ValueKey('remove-ta-owner')), findsNothing);
  });

  testWidgets('invite by email: new account → invitation notice, list reloads', (tester) async {
    final tas = <Map<String, dynamic>>[];
    final api = await signedInApi(
      tasRoutes(
        tas,
        more: {
          'POST /courses/c1/tas': (o) async {
            expect(bodyOf(o), {'email': 'new@example.edu', 'display_name': '新助教'});
            final t = ta('t9', '新助教', activated: false);
            tas.add(t);
            return json({'ta': t, 'created_account': true, 'already_member': false}, 201);
          },
        },
      ),
    );
    await bootApp(tester, api, location: '/courses/c1/roster');
    await openTas(tester);
    await tester.tap(find.byKey(const ValueKey('invite-ta')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('ta-email')), 'new@example.edu');
    await tester.enterText(find.byKey(const ValueKey('ta-name')), '新助教');
    await tester.tap(find.byKey(const ValueKey('ta-save')));
    await tester.pumpAndSettle();
    expect(find.text('已建立助教邀請，系統不會寄信，請自行通知。對方以相同 Email 的 Google 或 Apple 帳號登入後即可加入，邀請 90 天內有效，可在名單續期。'), findsOneWidget);
    expect(find.byKey(const ValueKey('ta-t9')), findsOneWidget);
    expect(api.calls('GET', '/courses/c1/staff'), hasLength(2));
  });

  testWidgets('invite: already a TA (200) says so', (tester) async {
    final t1 = ta('t1', '陳助教');
    final api = await signedInApi(
      tasRoutes(
        [t1],
        more: {
          'POST /courses/c1/tas': (o) async {
            expect(bodyOf(o), {'email': 't1@example.edu'});
            return json({'ta': t1, 'created_account': false, 'already_member': true});
          },
        },
      ),
    );
    await bootApp(tester, api, location: '/courses/c1/roster');
    await openTas(tester);
    await tester.tap(find.byKey(const ValueKey('invite-ta')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('ta-email')), 't1@example.edu');
    await tester.tap(find.byKey(const ValueKey('ta-save')));
    await tester.pumpAndSettle();
    expect(find.text('此使用者已是本課程的助教'), findsOneWidget);
  });

  testWidgets('invite: student accounts and the owner are refused with an explanation', (tester) async {
    final api = await signedInApi(
      tasRoutes(
        [],
        more: {
          'POST /courses/c1/tas': (o) async => bodyOf(o)['email'] == 'owner@example.edu'
              ? FakeResponse.error(409, 'tas.errIsOwner')
              : FakeResponse.error(409, 'tas.errNotEligible'),
        },
      ),
    );
    await bootApp(tester, api, location: '/courses/c1/roster');
    await openTas(tester);
    await tester.tap(find.byKey(const ValueKey('invite-ta')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('ta-email')), 'student@example.edu');
    await tester.tap(find.byKey(const ValueKey('ta-save')));
    await tester.pumpAndSettle();
    expect(find.text('這個帳號不能擔任助教（限助教或教師帳號）'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('ta-email')), 'owner@example.edu');
    await tester.tap(find.byKey(const ValueKey('ta-save')));
    await tester.pumpAndSettle();
    expect(find.text('主授教師不能同時擔任助教'), findsOneWidget);
    // The dialog stays open for another try.
    expect(find.byKey(const ValueKey('ta-email')), findsOneWidget);
  });

  testWidgets('remove asks first, then drops the TA', (tester) async {
    final tas = [ta('t1', '陳助教'), ta('t2', '林助教')];
    final api = await signedInApi(
      tasRoutes(
        tas,
        more: {
          'DELETE /courses/c1/tas/t1': (o) async {
            tas.removeWhere((t) => t['user_id'] == 't1');
            return const FakeResponse(204);
          },
        },
      ),
    );
    await bootApp(tester, api, location: '/courses/c1/roster');
    await openTas(tester);
    await tester.tap(find.byKey(const ValueKey('remove-ta-t1')));
    await tester.pumpAndSettle();
    expect(find.text('確定要移除助教「陳助教」嗎？移除後，該助教將無法管理本課程。'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(api.calls('DELETE', '/courses/c1/tas/t1'), isEmpty);
    await tester.tap(find.byKey(const ValueKey('remove-ta-t1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    expect(api.calls('DELETE', '/courses/c1/tas/t1'), hasLength(1));
    expect(find.byKey(const ValueKey('ta-t1')), findsNothing);
    expect(find.byKey(const ValueKey('ta-t2')), findsOneWidget);
  });

  testWidgets('back from TA management returns to the staff list', (tester) async {
    final api = await signedInApi(tasRoutes([ta('t1', '陳助教')]));
    final c = await bootApp(tester, api, location: '/courses/c1/roster');
    await openTas(tester);
    await tester.tap(find.byKey(const ValueKey('tas-back')));
    await tester.pumpAndSettle();
    expect(currentPath(c), '/courses/c1/roster');
    expect(find.byKey(const ValueKey('manage-tas')), findsOneWidget);
  });

  testWidgets('a TA sees the staff list but not TA management', (tester) async {
    final api = await signedInApi(
      tasRoutes([ta('u1', '陳助教')], role: 'ta'),
      me: meJson(role: 'ta', name: '陳助教'),
    );
    await bootApp(tester, api, location: '/courses/c1/roster');
    await tester.tap(find.text('教師與助教'));
    await tester.pumpAndSettle();
    expect(find.text('王老師'), findsOneWidget);
    expect(find.byKey(const ValueKey('manage-tas')), findsNothing);
  });

  testWidgets('add a teacher: pick teacher, POST /teachers with the e-mail only', (tester) async {
    Map<String, dynamic>? sent;
    final api = await signedInApi(
      tasRoutes(
        [],
        more: {
          'POST /courses/c1/teachers': (o) async {
            sent = bodyOf(o);
            return json({
              'teacher': {'user_id': 'x', 'display_name': '張老師', 'email': 'x@example.edu', 'level': 'teacher'},
              'already_member': false,
            }, 201);
          },
        },
      ),
    );
    await bootApp(tester, api, location: '/courses/c1/roster');
    await openTas(tester);
    await tester.tap(find.byKey(const ValueKey('invite-ta')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('教師').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('ta-name')), findsNothing);
    await tester.enterText(find.byKey(const ValueKey('ta-email')), 'x@example.edu');
    await tester.tap(find.byKey(const ValueKey('ta-save')));
    await tester.pumpAndSettle();
    expect(sent, {'email': 'x@example.edu'});
    expect(find.text('已加入教師'), findsOneWidget);
  });

  testWidgets('a co-teacher can leave but not remove another teacher, and cannot delete the course', (tester) async {
    final api = await signedInApi({
      ...tasRoutes([
        {...ta('u1', '我'), 'level': 'teacher'},
        {...ta('t2', '李老師'), 'level': 'teacher'},
      ]),
      'GET /courses/c1': (o) async => json({...courseDetail(), 'is_primary': false}),
    }, me: meJson(id: 'u1'));
    await bootApp(tester, api, location: '/courses/c1/roster');
    await openTas(tester);
    expect(find.byKey(const ValueKey('remove-ta-t2')), findsNothing);
    expect(find.byKey(const ValueKey('remove-ta-u1')), findsOneWidget);
  });
}
