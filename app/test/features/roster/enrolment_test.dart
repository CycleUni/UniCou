import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';
import 'roster_test.dart' show member;

const _location = '/courses/c1/roster/enrolment';
const _large = Size(1280, 1600);

Map<String, dynamic> _freeze() => {'id': 'f1', 'frozen_at': 1000, 'frozen_by_name': '王老師', 'student_count': 1, 'unfrozen_at': null};

Routes _routes({required bool Function() frozen, required bool Function() auditing, String role = 'owner'}) => {
  ...courseRoutes(detail: courseDetail(role: role)),
  'GET /courses/c1/roster-freeze': (o) async => json({'frozen': frozen() ? _freeze() : null, 'history': <Object>[]}),
  'GET /courses/c1/roster-diffs': (o) async => json({
    'results': [
      {
        'id': 'd1',
        'source': 'sync',
        'applied': false,
        'created_by_name': null,
        'created_at': 2000,
        'added': [
          {'email': 'new@example.edu', 'student_no': 'B9'},
        ],
        'removed': <Object>[],
        'missing': <Object>[],
      },
    ],
  }),
  'GET /courses/c1/members': (o) async => json({
    'results': o.queryParameters['role'] == 'withdrawn'
        ? [
            {...member(7), 'display_name': '退選生'},
          ]
        : [
            {...member(1), 'auditing': auditing()},
          ],
    'next_cursor': null,
  }),
};

void main() {
  testWidgets('shows differences and withdrawn students, marks an auditor, freezes after asking', (tester) async {
    var frozen = false;
    var auditing = false;
    Map<String, dynamic>? patched;
    final api = await signedInApi({
      ..._routes(frozen: () => frozen, auditing: () => auditing),
      'PATCH /courses/c1/members/u1': (o) async {
        patched = bodyOf(o);
        auditing = true;
        return json({'user_id': 'u1', 'auditing': true});
      },
      'POST /courses/c1/roster-freeze': (o) async {
        frozen = true;
        return json({'frozen': _freeze(), 'history': <Object>[]});
      },
    });
    await bootApp(tester, api, location: _location, size: _large);

    expect(find.textContaining('名單已凍結，未套用'), findsOneWidget);
    expect(find.text('退選生'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('diff-d1')));
    await tester.pumpAndSettle();
    expect(find.text('B9 · new@example.edu'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('audit-u1')));
    await tester.pumpAndSettle();
    expect(patched, {'auditing': true});

    await tester.tap(find.byKey(const ValueKey('freeze')));
    await tester.pumpAndSettle();
    expect(api.calls('POST', '/courses/c1/roster-freeze'), isEmpty);
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    expect(find.textContaining('由 王老師 凍結'), findsOneWidget);
    expect(find.byKey(const ValueKey('unfreeze')), findsOneWidget);

    // Frozen: auditing can no longer be switched.
    await tester.tap(find.byKey(const ValueKey('audit-u1')));
    await tester.pumpAndSettle();
    expect(api.calls('PATCH', '/courses/c1/members/u1'), hasLength(1));
  });

  testWidgets('a teaching assistant sees the state but cannot freeze', (tester) async {
    final api = await signedInApi(_routes(frozen: () => false, auditing: () => false, role: 'ta'));
    await bootApp(tester, api, location: _location, size: _large);
    expect(find.byKey(const ValueKey('freeze-state')), findsOneWidget);
    expect(find.byKey(const ValueKey('freeze')), findsNothing);
  });
}
