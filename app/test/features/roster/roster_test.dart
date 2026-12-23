import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/features/roster/csv_picker.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

Map<String, dynamic> member(int seat, {bool activated = true}) => {
  'user_id': 'u$seat',
  'display_name': '學生$seat',
  'email': 's$seat@example.edu',
  'student_no': 'B$seat',
  'seat_no': seat,
  'course_role': 'student',
  'joined_via': 'import',
  'activated': activated,
  'joined_at': 1,
};

/// 60 students served 25 per page, cursor = next seat number.
Routes rosterRoutes(List<Map<String, dynamic>> students, {List<String>? cursors}) => {
  ...courseRoutes(),
  'GET /courses/c1/members': (o) async {
    cursors?.add('${o.queryParameters['cursor']}');
    if (o.queryParameters['role'] == 'staff') {
      return json({
        'results': [
          {...member(0), 'user_id': 'owner', 'display_name': '王老師', 'course_role': 'owner', 'seat_no': null},
        ],
        'next_cursor': null,
      });
    }
    final from = int.tryParse('${o.queryParameters['cursor'] ?? 0}') ?? 0;
    final page = students.skip(from).take(25).toList();
    final next = from + 25 < students.length ? '${from + 25}' : null;
    return json({'results': page, 'next_cursor': next});
  },
};

void main() {
  testWidgets('cursor scroll loads the next page', (tester) async {
    final cursors = <String>[];
    final api = await signedInApi(rosterRoutes([for (var i = 1; i <= 60; i++) member(i)], cursors: cursors));
    await bootApp(tester, api, location: '/courses/c1/roster');
    expect(find.text('學生1'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('學生40'), 500, scrollable: find.byType(Scrollable).last);
    await tester.pumpAndSettle();
    expect(find.text('學生40'), findsOneWidget);
    expect(cursors, containsAllInOrder(['null', '25']));
  });

  testWidgets('search filters by name, student no or email across all pages', (tester) async {
    final api = await signedInApi(rosterRoutes([for (var i = 1; i <= 60; i++) member(i)]));
    await bootApp(tester, api, location: '/courses/c1/roster');
    await tester.enterText(find.byKey(const ValueKey('roster-search')), 'B55');
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
    expect(find.text('學生55'), findsOneWidget);
    expect(find.text('學生1'), findsNothing);
    await tester.enterText(find.byKey(const ValueKey('roster-search')), 'nobody');
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
    expect(find.text('找不到符合的成員'), findsOneWidget);
  });

  testWidgets('remove asks first, then drops the row', (tester) async {
    var removed = '';
    final api = await signedInApi({
      ...rosterRoutes([member(1), member(2, activated: false)]),
      'DELETE /courses/c1/members/u1': (o) async {
        removed = 'u1';
        return const FakeResponse(204);
      },
    });
    await bootApp(tester, api, location: '/courses/c1/roster');
    expect(find.text('邀請中'), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('member-u1')),
        matching: find.byWidgetPredicate((w) => w is UIconButton && w.tooltip == '退選'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    expect(removed, 'u1');
    expect(find.text('學生1'), findsNothing);
    expect(find.text('學生2'), findsOneWidget);
  });

  testWidgets('empty roster offers import and single add; single add reloads with a new account', (tester) async {
    final students = <Map<String, dynamic>>[];
    final api = await signedInApi({
      ...rosterRoutes(students),
      'POST /courses/c1/members': (o) async {
        expect(bodyOf(o), {'email': 'new@example.edu', 'student_no': 'B9'});
        students.add(member(1));
        return json({'user_id': 'u1', 'created_account': true, 'already_member': false}, 201);
      },
    });
    await bootApp(tester, api, location: '/courses/c1/roster');
    expect(find.byKey(const ValueKey('roster-empty')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('add-member')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('member-email')), 'new@example.edu');
    await tester.enterText(find.byKey(const ValueKey('member-student-no')), 'B9');
    await tester.tap(find.widgetWithText(UButton, '新增'));
    await tester.pumpAndSettle();
    expect(find.text('已建立邀請。對方以相同 Email 的 Google 或 Apple 帳號登入後即可加入，邀請 90 天內有效，可在名單續期。'), findsOneWidget);
    expect(find.text('學生1'), findsOneWidget);
  });

  testWidgets('staff segment lists owners and TAs without remove actions', (tester) async {
    final api = await signedInApi(rosterRoutes([member(1)]));
    await bootApp(tester, api, location: '/courses/c1/roster');
    await tester.tap(find.text('教師與助教'));
    await tester.pumpAndSettle();
    expect(find.text('王老師'), findsOneWidget);
    expect(find.byWidgetPredicate((w) => w is UIconButton && w.tooltip == '退選'), findsNothing);
  });

  testWidgets('a failed first page shows the error with retry', (tester) async {
    final api = await signedInApi({
      ...courseRoutes(),
      'GET /courses/c1/members': (o) async => FakeResponse.error(500, 'common.errInternal'),
    });
    await bootApp(tester, api, location: '/courses/c1/roster');
    expect(find.text('重試'), findsOneWidget);
  });

  test('decodeCsv strips the UTF-8 BOM', () {
    expect(decodeCsv(Uint8List.fromList([0xEF, 0xBB, 0xBF, 0x61])), 'a');
  });

  for (final size in [const Size(1280, 900), const Size(390, 844)]) {
    testWidgets('toolbar at ${size.width.toInt()} px: add is listed, import and seat order sit in "more"; groups is a segment', (
      tester,
    ) async {
      final api = await signedInApi(rosterRoutes([member(1)]));
      await bootApp(tester, api, location: '/courses/c1/roster', size: size);
      expect(find.byKey(const ValueKey('add-member')), findsOneWidget);
      expect(find.byKey(const ValueKey('import-roster')), findsNothing);
      expect(find.byKey(const ValueKey('reorder-seats')), findsNothing);
      expect(find.byKey(const ValueKey('open-groups')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('roster-more')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('import-roster')), findsOneWidget);
      expect(find.byKey(const ValueKey('reorder-seats')), findsOneWidget);
      await tester.tapAt(const Offset(2, 2)); // dismiss the menu
      await tester.pumpAndSettle();
      // Groups: a view of the same page, no toolbar actions of the student list.
      await tester.tap(find.descendant(of: find.byType(USegmented<String>), matching: find.text('分組')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('roster-groups')), findsOneWidget);
      expect(find.byKey(const ValueKey('add-member')), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
