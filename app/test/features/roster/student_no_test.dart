import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

Map<String, dynamic> person(int n, String? state, {String? no = 'B1', String? taken}) => {
  'user_id': 'u$n',
  'display_name': '學生$n',
  'email': 's$n@example.edu',
  'student_no': no,
  'student_no_state': state,
  'student_no_taken': taken,
  'seat_no': n,
  'course_role': 'student',
  'joined_via': 'import',
  'activated': true,
};

/// Serves [all] like the API: `student_no_state` narrows it, and the count of conflicts comes with every page.
Routes membersRoutes(List<Map<String, dynamic>> all, {List<Map<String, dynamic>>? queries}) => {
  ...courseRoutes(),
  'GET /courses/c1/members': (o) async {
    queries?.add(Map<String, dynamic>.from(o.queryParameters));
    final state = o.queryParameters['student_no_state'];
    return json({
      'results': [
        for (final m in all)
          if (state == null || m['student_no_state'] == state || (state == 'conflict' && m['student_no_taken'] != null)) m,
      ],
      'next_cursor': null,
      'student_no_conflicts': all.where((m) => m['student_no_state'] == 'conflict' || m['student_no_taken'] != null).length,
    });
  },
};

Future<void> openMenu(WidgetTester tester, String key) async {
  await tester.tap(find.byKey(ValueKey(key)));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('typed-in and conflicting numbers are marked and get a menu; confirmed ones do not', (tester) async {
    final api = await signedInApi(
      membersRoutes([person(1, 'claimed'), person(2, 'conflict', no: 'B2'), person(3, 'confirmed', no: 'B3'), person(4, null, no: null)]),
    );
    await bootApp(tester, api, location: '/courses/c1/roster', size: const Size(1280, 900));
    expect(find.byKey(const ValueKey('no-claimed-u1')), findsOneWidget);
    expect(find.byKey(const ValueKey('no-conflict-u2')), findsOneWidget);
    expect(find.byKey(const ValueKey('member-menu-u1')), findsOneWidget);
    expect(find.byKey(const ValueKey('member-menu-u2')), findsOneWidget);
    for (final n in [3, 4]) {
      expect(find.byKey(ValueKey('no-claimed-u$n')), findsNothing);
      expect(find.byKey(ValueKey('no-conflict-u$n')), findsNothing);
    }
    expect(find.byKey(const ValueKey('member-menu-u3')), findsNothing);
    expect(find.byKey(const ValueKey('member-menu-u4')), findsOneWidget);
    expect(find.text('1 位學生的學號衝突，請確認學號歸屬。'), findsOneWidget);
  });

  testWidgets('the notice narrows the list to conflicts and back', (tester) async {
    final queries = <Map<String, dynamic>>[];
    final api = await signedInApi(membersRoutes([person(1, 'conflict'), person(2, 'confirmed', no: 'B2')], queries: queries));
    await bootApp(tester, api, location: '/courses/c1/roster', size: const Size(1280, 900));
    expect(find.text('學生2'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('student-no-conflicts-toggle')));
    await tester.pumpAndSettle();
    expect(queries.last['student_no_state'], 'conflict');
    expect(find.text('學生1'), findsOneWidget);
    expect(find.text('學生2'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('student-no-conflicts-toggle')));
    await tester.pumpAndSettle();
    expect(queries.last.containsKey('student_no_state'), isFalse);
    expect(find.text('學生2'), findsOneWidget);
  });

  testWidgets('seat order started while only conflicts show lists every student', (tester) async {
    final api = await signedInApi(membersRoutes([person(1, 'conflict'), person(2, 'confirmed', no: 'B2')]));
    await bootApp(tester, api, location: '/courses/c1/roster', size: const Size(1280, 900));
    await tester.tap(find.byKey(const ValueKey('student-no-conflicts-toggle')));
    await tester.pumpAndSettle();
    expect(find.text('學生2'), findsNothing);
    await openMenu(tester, 'roster-more');
    await tester.tap(find.byKey(const ValueKey('reorder-seats')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('seat-u1')), findsOneWidget);
    expect(find.byKey(const ValueKey('seat-u2')), findsOneWidget);
  });

  testWidgets('confirm asks first and sends an empty body; the notice goes once nothing conflicts', (tester) async {
    final all = [person(1, 'conflict'), person(2, 'conflict')];
    Map<String, dynamic>? sent;
    final api = await signedInApi({
      ...membersRoutes(all),
      'PATCH /courses/c1/members/u2/student-no': (o) async {
        sent = bodyOf(o);
        all[0]
          ..['student_no'] = null
          ..['student_no_state'] = null;
        all[1]['student_no_state'] = 'confirmed';
        return json({'user_id': 'u2', 'student_no': 'B1', 'student_no_state': 'confirmed'});
      },
    });
    await bootApp(tester, api, location: '/courses/c1/roster', size: const Size(1280, 900));
    expect(find.byKey(const ValueKey('student-no-conflicts')), findsOneWidget);
    await openMenu(tester, 'member-menu-u2');
    await tester.tap(find.byKey(const ValueKey('no-confirm')));
    await tester.pumpAndSettle();
    expect(find.textContaining('B1'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    expect(sent, <String, dynamic>{});
    expect(find.byKey(const ValueKey('student-no-conflicts')), findsNothing);
    expect(find.byKey(const ValueKey('no-conflict-u2')), findsNothing);
  });

  testWidgets('change sends the new number; a taken number shows the field error and keeps the dialog', (tester) async {
    final bodies = <Map<String, dynamic>>[];
    final all = [person(1, 'claimed')];
    final api = await signedInApi({
      ...membersRoutes(all),
      'PATCH /courses/c1/members/u1/student-no': (o) async {
        final body = bodyOf(o);
        bodies.add(body);
        if (body['student_no'] == 'TAKEN') {
          return FakeResponse.error(
            400,
            'common.errValidation',
            extra: {
              'fields': {'student_no': 'roster.validation.studentNoTaken'},
            },
          );
        }
        all[0]
          ..['student_no'] = body['student_no']
          ..['student_no_state'] = 'confirmed';
        return json({'user_id': 'u1', 'student_no': body['student_no'], 'student_no_state': 'confirmed'});
      },
    });
    await bootApp(tester, api, location: '/courses/c1/roster', size: const Size(1280, 900));
    await openMenu(tester, 'member-menu-u1');
    await tester.tap(find.byKey(const ValueKey('no-change')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('change-student-no')), 'TAKEN');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('change-student-no-save')));
    await tester.pumpAndSettle();
    expect(find.text('學號已被使用'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('change-student-no')), 'B9');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('change-student-no-save')));
    await tester.pumpAndSettle();
    expect(bodies, [
      {'student_no': 'TAKEN'},
      {'student_no': 'B9'},
    ]);
    expect(find.byKey(const ValueKey('change-student-no')), findsNothing);
    expect(find.textContaining('B9'), findsOneWidget);
    expect(find.byKey(const ValueKey('no-claimed-u1')), findsNothing);
  });

  testWidgets('clear asks first and sends null', (tester) async {
    Map<String, dynamic>? sent;
    final all = [person(1, 'conflict')];
    final api = await signedInApi({
      ...membersRoutes(all),
      'PATCH /courses/c1/members/u1/student-no': (o) async {
        sent = bodyOf(o);
        all[0]
          ..['student_no'] = null
          ..['student_no_state'] = null;
        return json({'user_id': 'u1', 'student_no': null, 'student_no_state': null});
      },
    });
    await bootApp(tester, api, location: '/courses/c1/roster', size: const Size(1280, 900));
    await openMenu(tester, 'member-menu-u1');
    await tester.tap(find.byKey(const ValueKey('no-clear')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    expect(sent, {'student_no': null});
    // With no number left, the menu offers to set one instead of settling it.
    await openMenu(tester, 'member-menu-u1');
    expect(find.byKey(const ValueKey('no-set')), findsOneWidget);
    expect(find.byKey(const ValueKey('no-clear')), findsNothing);
  });

  testWidgets('an archived course shows the marks but offers no settling', (tester) async {
    final api = await signedInApi({
      ...membersRoutes([person(1, 'conflict')]),
      ...courseRoutes(detail: {...courseDetail(), 'archived_at': 1}),
    });
    await bootApp(tester, api, location: '/courses/c1/roster', size: const Size(1280, 900));
    expect(find.byKey(const ValueKey('no-conflict-u1')), findsOneWidget);
    expect(find.byKey(const ValueKey('member-menu-u1')), findsNothing);
    expect(find.byKey(const ValueKey('student-no-conflicts')), findsNothing);
  });

  testWidgets('settling the last conflict while only conflicts show brings the whole roster back', (tester) async {
    final all = [person(1, 'conflict'), person(2, 'conflict'), person(3, 'confirmed', no: 'B3')];
    final api = await signedInApi({
      ...membersRoutes(all),
      'PATCH /courses/c1/members/u2/student-no': (o) async {
        all[0]
          ..['student_no'] = null
          ..['student_no_state'] = null;
        all[1]['student_no_state'] = 'confirmed';
        return json({'user_id': 'u2', 'student_no': 'B1', 'student_no_state': 'confirmed'});
      },
    });
    await bootApp(tester, api, location: '/courses/c1/roster', size: const Size(1280, 900));
    await tester.tap(find.byKey(const ValueKey('student-no-conflicts-toggle')));
    await tester.pumpAndSettle();
    await openMenu(tester, 'member-menu-u2');
    await tester.tap(find.byKey(const ValueKey('no-confirm')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('roster-empty')), findsNothing);
    expect(find.byKey(const ValueKey('student-no-conflicts')), findsNothing);
    for (final n in [1, 2, 3]) {
      expect(find.text('學生$n'), findsOneWidget);
    }
  });

  testWidgets('somebody else settling the last conflict (a live hint) switches the filter off', (tester) async {
    final all = [person(1, 'conflict'), person(2, 'confirmed', no: 'B2')];
    final queries = <Map<String, dynamic>>[];
    final api = await signedInApi({...membersRoutes(all, queries: queries), ...liveTicketRoutes()});
    await bootApp(tester, api, location: '/courses/c1/roster', size: const Size(1280, 900));
    await connectLive(tester, api);
    await tester.tap(find.byKey(const ValueKey('student-no-conflicts-toggle')));
    await tester.pumpAndSettle();
    expect(find.text('學生2'), findsNothing);
    all[0]['student_no_state'] = 'confirmed';
    api.live.last.push('course.changed', data: {'course_id': 'c1', 'scope': 'roster'});
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('roster-empty')), findsNothing);
    expect(find.text('學生1'), findsOneWidget);
    expect(find.text('學生2'), findsOneWidget);
    expect(queries.last.containsKey('student_no_state'), isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('removing the last student in conflict while only conflicts show brings the whole roster back', (tester) async {
    final all = [person(1, 'conflict'), person(2, 'confirmed', no: 'B2')];
    final api = await signedInApi({
      ...membersRoutes(all),
      'DELETE /courses/c1/members/u1': (o) async {
        all.removeAt(0);
        return const FakeResponse(204);
      },
    });
    await bootApp(tester, api, location: '/courses/c1/roster', size: const Size(1280, 900));
    await tester.tap(find.byKey(const ValueKey('student-no-conflicts-toggle')));
    await tester.pumpAndSettle();
    await openMenu(tester, 'member-menu-u1');
    await tester.tap(find.byKey(const ValueKey('remove-member')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('roster-empty')), findsNothing);
    expect(find.text('學生2'), findsOneWidget);
  });

  testWidgets('a student without a number gets 設定學號: the change dialog, a taken number on the field, then saved', (tester) async {
    final bodies = <Map<String, dynamic>>[];
    final all = [person(1, null, no: null)];
    final api = await signedInApi({
      ...membersRoutes(all),
      'PATCH /courses/c1/members/u1/student-no': (o) async {
        final body = bodyOf(o);
        bodies.add(body);
        if (body['student_no'] == 'TAKEN') {
          return FakeResponse.error(
            400,
            'common.errValidation',
            extra: {
              'fields': {'student_no': 'roster.validation.studentNoTaken'},
            },
          );
        }
        all[0]
          ..['student_no'] = body['student_no']
          ..['student_no_state'] = 'confirmed';
        return json({'user_id': 'u1', 'student_no': body['student_no'], 'student_no_state': 'confirmed'});
      },
    });
    await bootApp(tester, api, location: '/courses/c1/roster', size: const Size(1280, 900));
    await openMenu(tester, 'member-menu-u1');
    expect(find.byKey(const ValueKey('remove-member')), findsOneWidget);
    for (final other in ['no-confirm', 'no-change', 'no-clear']) {
      expect(find.byKey(ValueKey(other)), findsNothing);
    }
    await tester.tap(find.byKey(const ValueKey('no-set')));
    await tester.pumpAndSettle();
    expect(find.text('設定學號'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('change-student-no')), 'TAKEN');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('change-student-no-save')));
    await tester.pumpAndSettle();
    expect(find.text('學號已被使用'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('change-student-no')), 'B9');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('change-student-no-save')));
    await tester.pumpAndSettle();
    expect(bodies.last, {'student_no': 'B9'});
    expect(find.textContaining('B9'), findsOneWidget);
    expect(find.byKey(const ValueKey('member-menu-u1')), findsNothing);
  });

  /// 學生1 holds B1; 學生2 joined with it and has no number.
  List<Map<String, dynamic>> takenRoster() => [person(1, 'confirmed'), person(2, null, no: null, taken: 'B1')];

  testWidgets('a number that was taken at joining is marked, counted and found; the holder is not marked', (tester) async {
    final api = await signedInApi(membersRoutes(takenRoster()));
    await bootApp(tester, api, location: '/courses/c1/roster', size: const Size(1280, 900));
    expect(find.byKey(const ValueKey('no-conflict-u2')), findsOneWidget);
    expect(find.text('加入時填的學號 B1 已有人使用'), findsOneWidget);
    expect(find.byKey(const ValueKey('no-conflict-u1')), findsNothing);
    expect(find.text('1 位學生的學號衝突，請確認學號歸屬。'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('student-no-conflicts-toggle')));
    await tester.pumpAndSettle();
    expect(find.text('學生1'), findsNothing);
    expect(find.text('學生2'), findsOneWidget);
    // There is no number to confirm.
    await openMenu(tester, 'member-menu-u2');
    expect(find.byKey(const ValueKey('no-confirm')), findsNothing);
    expect(find.byKey(const ValueKey('no-clear')), findsNothing);
  });

  testWidgets('設定學號 starts with the number that was taken; saving it ends the mark', (tester) async {
    final all = takenRoster();
    Map<String, dynamic>? sent;
    final api = await signedInApi({
      ...membersRoutes(all),
      'PATCH /courses/c1/members/u2/student-no': (o) async {
        sent = bodyOf(o);
        all[1]
          ..['student_no'] = sent!['student_no']
          ..['student_no_state'] = 'confirmed'
          ..['student_no_taken'] = null;
        return json({'user_id': 'u2', 'student_no': sent!['student_no'], 'student_no_state': 'confirmed'});
      },
    });
    await bootApp(tester, api, location: '/courses/c1/roster', size: const Size(1280, 900));
    await openMenu(tester, 'member-menu-u2');
    await tester.tap(find.byKey(const ValueKey('no-set')));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const ValueKey('change-student-no')), matching: find.text('B1')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('change-student-no-save')));
    await tester.pumpAndSettle();
    expect(sent, {'student_no': 'B1'});
    expect(find.byKey(const ValueKey('no-taken-u2')), findsNothing);
    expect(find.byKey(const ValueKey('student-no-conflicts')), findsNothing);
  });

  testWidgets('a taken number can be dismissed: asked first, then the student stays without a number', (tester) async {
    final all = takenRoster();
    Map<String, dynamic>? sent;
    final api = await signedInApi({
      ...membersRoutes(all),
      'PATCH /courses/c1/members/u2/student-no': (o) async {
        sent = bodyOf(o);
        all[1]['student_no_taken'] = null;
        return json({'user_id': 'u2', 'student_no': null, 'student_no_state': null});
      },
    });
    await bootApp(tester, api, location: '/courses/c1/roster', size: const Size(1280, 900));
    await openMenu(tester, 'member-menu-u2');
    await tester.tap(find.byKey(const ValueKey('no-dismiss')));
    await tester.pumpAndSettle();
    expect(sent, isNull);
    expect(find.textContaining('維持沒有學號'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    expect(sent, {'student_no': null});
    expect(find.byKey(const ValueKey('no-taken-u2')), findsNothing);
    expect(find.byKey(const ValueKey('student-no-conflicts')), findsNothing);
    await openMenu(tester, 'member-menu-u2');
    expect(find.byKey(const ValueKey('no-dismiss')), findsNothing);
  });

  testWidgets('no 設定學號 for staff rows or in an archived course', (tester) async {
    final api = await signedInApi({
      ...membersRoutes([person(1, null, no: null)]),
      ...courseRoutes(detail: {...courseDetail(), 'archived_at': 1}),
    });
    await bootApp(tester, api, location: '/courses/c1/roster', size: const Size(1280, 900));
    expect(find.byKey(const ValueKey('member-menu-u1')), findsNothing);
  });

  testWidgets('a staff row with no number has no menu', (tester) async {
    final api = await signedInApi(
      membersRoutes([
        {...person(1, null, no: null), 'course_role': 'ta'},
      ]),
    );
    await bootApp(tester, api, location: '/courses/c1/roster', size: const Size(1280, 900));
    expect(find.text('學生1'), findsOneWidget);
    expect(find.byKey(const ValueKey('member-menu-u1')), findsNothing);
  });
}
