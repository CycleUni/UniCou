import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

Map<String, dynamic> gm(int seat, {bool staff = true}) => {
  'user_id': 'u$seat',
  'display_name': '學生$seat',
  'student_no': staff ? 'B$seat' : null,
  'seat_no': seat,
};

Map<String, dynamic> group(String id, String name, List<int> seats, {bool staff = true}) => {
  'id': id,
  'name': name,
  'sort': 0,
  'created_at': 1,
  'members': [for (final s in seats) gm(s, staff: staff)],
};

/// Staff view: g1 = 1,2; g2 = 3; 4 and 5 ungrouped.
Map<String, dynamic> staffGroups() => {
  'groups': [
    group('g1', '第 01 組', [1, 2]),
    group('g2', '第 02 組', [3]),
  ],
  'ungrouped': [gm(4), gm(5)],
};

void main() {
  testWidgets('roster opens the groups page: groups with members and the ungrouped students', (tester) async {
    final api = await signedInApi({
      ...courseRoutes(),
      'GET /courses/c1/members': (o) async => json({'results': <Object>[], 'next_cursor': null}),
      'GET /courses/c1/groups': (o) async => json(staffGroups()),
    });
    await bootApp(tester, api, location: '/courses/c1/roster', size: const Size(1280, 900));
    await tester.tap(find.byKey(const ValueKey('open-groups')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('add-group')), findsOneWidget);
    expect(find.text('第 01 組（2 人）'), findsOneWidget);
    expect(find.text('第 02 組（1 人）'), findsOneWidget);
    expect(find.text('未分組（2 人）'), findsOneWidget);
    expect(find.text('1 學生1'), findsOneWidget);
    expect(find.text('5 學生5'), findsOneWidget);
  });

  testWidgets('add (blank name → server numbers it), rename, delete after confirming', (tester) async {
    final posted = <Map<String, dynamic>>[];
    final patched = <Map<String, dynamic>>[];
    final api = await signedInApi({
      ...courseRoutes(),
      'GET /courses/c1/groups': (o) async => json(staffGroups()),
      'POST /courses/c1/groups': (o) async {
        posted.add(bodyOf(o));
        return json(group('g3', '第 03 組', []), 201);
      },
      'PATCH /groups/g2': (o) async {
        patched.add(bodyOf(o));
        return json(group('g2', '報告組', [3]));
      },
      'DELETE /groups/g1': (o) async => const FakeResponse(204),
    });
    await bootApp(tester, api, location: '/courses/c1/roster/groups', size: const Size(1280, 900));

    await tester.tap(find.byKey(const ValueKey('add-group')));
    await tester.pumpAndSettle();
    expect(find.text('留白會自動命名'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('group-name-save')));
    await tester.pumpAndSettle();
    expect(posted.single, isEmpty);

    await tester.tap(find.byKey(const ValueKey('group-rename-g2')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('group-name')), '報告組');
    await tester.tap(find.byKey(const ValueKey('group-name-save')));
    await tester.pumpAndSettle();
    expect(patched.single, {'name': '報告組'});

    await tester.tap(find.byKey(const ValueKey('group-delete-g1')));
    await tester.pumpAndSettle();
    expect(find.text('確定刪除「第 01 組」？組員會變成未分組。'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    expect(api.calls('DELETE', '/groups/g1'), hasLength(1));
  });

  testWidgets('edit members: others show where they are, PUT sends the ticked students in seat order', (tester) async {
    List<dynamic>? put;
    final api = await signedInApi({
      ...courseRoutes(),
      'GET /courses/c1/groups': (o) async => json(staffGroups()),
      'PUT /groups/g2/members': (o) async {
        put = bodyOf(o)['user_ids'] as List<dynamic>;
        return json(group('g2', '第 02 組', [1, 3, 5]));
      },
    });
    await bootApp(tester, api, location: '/courses/c1/roster/groups', size: const Size(1280, 900));
    await tester.tap(find.byKey(const ValueKey('group-members-g2')));
    await tester.pumpAndSettle();
    expect(find.text('B1 · 目前在「第 01 組」'), findsOneWidget);
    expect(find.text('B4 · 未分組'), findsOneWidget);
    expect(tester.widget<UCheckRow>(find.byKey(const ValueKey('pick-member-u3'))).value, isTrue);

    await tester.tap(find.byKey(const ValueKey('pick-member-u5')));
    await tester.tap(find.byKey(const ValueKey('pick-member-u1')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('members-save')));
    await tester.pumpAndSettle();
    expect(put, ['u1', 'u3', 'u5']);
  });

  testWidgets('auto-group checks the count, replaces everything; disband asks first', (tester) async {
    var view = staffGroups();
    Map<String, dynamic>? auto;
    final api = await signedInApi({
      ...courseRoutes(),
      'GET /courses/c1/groups': (o) async => json(view),
      'POST /courses/c1/groups/auto': (o) async {
        auto = bodyOf(o);
        view = {
          'groups': [
            group('n1', '第 01 組', [1, 4, 5]),
            group('n2', '第 02 組', [2, 3]),
          ],
          'ungrouped': <Object>[],
        };
        return json(view);
      },
      'DELETE /courses/c1/groups': (o) async {
        view = {
          'groups': <Object>[],
          'ungrouped': [for (var i = 1; i <= 5; i++) gm(i)],
        };
        return const FakeResponse(204);
      },
    });
    await bootApp(tester, api, location: '/courses/c1/roster/groups', size: const Size(1280, 900));
    await tester.tap(find.byKey(const ValueKey('auto-group')));
    await tester.pumpAndSettle();
    expect(find.text('隨機平均分配 5 位學生，會取代現有的所有分組。'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('auto-count')), '9');
    await tester.pump();
    expect(find.text('請輸入 1～5'), findsOneWidget);
    expect(tester.widget<UButton>(find.byKey(const ValueKey('auto-group-go'))).onPressed, isNull);
    await tester.enterText(find.byKey(const ValueKey('auto-count')), '2');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('auto-group-go')));
    await tester.pumpAndSettle();
    expect(auto, {'group_count': 2});
    expect(find.text('第 01 組（3 人）'), findsOneWidget);
    expect(find.byKey(const ValueKey('ungrouped')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('disband-groups')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    expect(api.calls('DELETE', '/courses/c1/groups'), hasLength(1));
    expect(find.byKey(const ValueKey('groups-empty')), findsOneWidget);
    expect(find.text('未分組（5 人）'), findsOneWidget);
  });

  testWidgets('a taken name is reported and the list is reloaded', (tester) async {
    final api = await signedInApi({
      ...courseRoutes(),
      'GET /courses/c1/groups': (o) async => json(staffGroups()),
      'PATCH /groups/g2': (o) async => FakeResponse.error(409, 'group.errNameTaken'),
    });
    await bootApp(tester, api, location: '/courses/c1/roster/groups', size: const Size(1280, 900));
    final loads = api.calls('GET', '/courses/c1/groups').length;
    await tester.tap(find.byKey(const ValueKey('group-rename-g2')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('group-name')), '第 01 組');
    await tester.tap(find.byKey(const ValueKey('group-name-save')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('groups-toast')), findsOneWidget);
    expect(api.calls('GET', '/courses/c1/groups').length, greaterThan(loads));
  });

  testWidgets('S-ROS-01: a student sees their own group from the course app bar', (tester) async {
    final api = await signedInApi({
      ...courseRoutes(detail: courseDetail(role: 'student')),
      ...liveTicketRoutes(),
      'GET /courses/c1/groups': (o) async => json({
        'groups': [
          group('g1', '第 01 組', [1, 2], staff: false),
        ],
        'ungrouped': null,
      }),
    }, me: meJson(id: 'u1', role: 'student', name: '學生1'));
    await bootApp(tester, api, location: '/courses/c1', settle: false);
    await tester.tap(find.byKey(const ValueKey('my-group')));
    await pumpFrames(tester);
    expect(find.text('我的組別：第 01 組'), findsOneWidget);
    expect(find.text('1 學生1'), findsOneWidget);
    expect(find.text('2 學生2'), findsOneWidget);
  });

  testWidgets('a student without a group is told so; staff have no my-group button', (tester) async {
    final student = await signedInApi({
      ...courseRoutes(detail: courseDetail(role: 'student')),
      ...liveTicketRoutes(),
      'GET /courses/c1/groups': (o) async => json({'groups': <Object>[], 'ungrouped': null}),
    }, me: meJson(role: 'student'));
    await bootApp(tester, student, location: '/courses/c1', settle: false);
    await tester.tap(find.byKey(const ValueKey('my-group')));
    await pumpFrames(tester);
    expect(find.byKey(const ValueKey('my-group-none')), findsOneWidget);
    expect(find.text('你還沒有被分到組別'), findsOneWidget);
  });

  testWidgets('staff do not get the my-group button', (tester) async {
    final staff = await signedInApi({...courseRoutes(), ...liveTicketRoutes()});
    await bootApp(tester, staff, location: '/courses/c1', settle: false);
    expect(find.byKey(const ValueKey('my-group')), findsNothing);
  });
}
