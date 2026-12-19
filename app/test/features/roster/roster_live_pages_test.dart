import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../assignments/assignments_test.dart' show hwJson, subJson;
import 'groups_test.dart' as g show group;
import 'roster_test.dart' show member;
import 'tas_test.dart' show ta, tasRoutes;

/// The other screens that follow the roster (docs/02-SDD.md 9.4.4): enrolment, TAs, a student's own course, the submissions list.
Finder key(String k) => find.byKey(ValueKey(k));

const _hint = {'course_id': 'c1', 'scope': 'roster'};

void main() {
  testWidgets('enrolment: a freeze by another teacher and a join read the page once, with no blank', (tester) async {
    var frozen = false;
    var students = [member(1)];
    final api = await signedInApi({
      ...courseRoutes(),
      ...liveTicketRoutes(),
      'GET /courses/c1/roster-freeze': (o) async => json({
        'frozen': frozen ? {'id': 'f1', 'frozen_at': 1000, 'frozen_by_name': '王老師', 'student_count': 1, 'unfrozen_at': null} : null,
        'history': <Object>[],
      }),
      'GET /courses/c1/roster-diffs': (o) async => json({'results': <Object>[]}),
      'GET /courses/c1/members': (o) async =>
          json({'results': o.queryParameters['role'] == 'withdrawn' ? <Object>[] : students, 'next_cursor': null}),
    });
    await bootApp(tester, api, location: '/courses/c1/roster/enrolment', size: const Size(1280, 1600));
    await connectLive(tester, api);
    expect(find.text('學生2'), findsNothing);
    expect(key('unfreeze'), findsNothing);
    frozen = true;
    students = [member(1), member(2)];
    api.live.last.push('course.changed', data: _hint);
    await tester.pumpAndSettle();
    expect(key('unfreeze'), findsOneWidget);
    expect(find.text('學生2'), findsOneWidget);
    expect(api.calls('GET', '/courses/c1/roster-freeze'), hasLength(2));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('TAs: another teacher adds one, the list follows', (tester) async {
    final tas = <Map<String, dynamic>>[];
    final api = await signedInApi({...tasRoutes(tas), ...liveTicketRoutes()});
    await bootApp(tester, api, location: '/courses/c1/roster');
    await connectLive(tester, api);
    await tester.tap(find.text('教師與助教'));
    await tester.pumpAndSettle();
    await tester.tap(key('manage-tas'));
    await tester.pumpAndSettle();
    expect(find.text('陳助教'), findsNothing);
    tas.add(ta('t1', '陳助教'));
    api.live.last.push('course.changed', data: _hint);
    await tester.pumpAndSettle();
    expect(find.text('陳助教'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a student removed while in the course: the course is read again and ends as refused, with a back button', (tester) async {
    var calls = 0;
    final api = await signedInApi({
      ...courseRoutes(detail: courseDetail(role: 'student')),
      ...liveTicketRoutes(),
      'GET /courses/c1': (o) async => ++calls == 1 ? json(courseDetail(role: 'student')) : FakeResponse.error(403, 'common.errForbidden'),
      'GET /courses/c1/badges': (o) async => json({'announcements': 0, 'assignments': 0, 'discussions': 0}),
    }, me: meJson(id: 'u1', role: 'student', name: '學生1'));
    await bootApp(tester, api, location: '/courses/c1/announcements');
    await connectLive(tester, api);
    expect(key('course-title'), findsOneWidget);
    api.live.last.push('course.changed', data: _hint); // sent to this student's own sockets
    await tester.pumpAndSettle();
    expect(calls, 2);
    expect(key('course-title'), findsNothing);
    expect(find.byType(UBackButton), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('staff in a course that has students do not read the course on a roster hint', (tester) async {
    final api = await signedInApi({
      ...courseRoutes(detail: {...courseDetail(), 'student_count': 5}),
      ...liveTicketRoutes(),
      'GET /courses/c1/members': (o) async => json({'results': <Object>[], 'next_cursor': null}),
    });
    await bootApp(tester, api, location: '/courses/c1/roster');
    await connectLive(tester, api);
    final start = api.calls('GET', '/courses/c1').length;
    api.live.last.push('course.changed', data: _hint);
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/courses/c1'), hasLength(start));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a student sees their own group follow the teacher while the dialog is open', (tester) async {
    var calls = 0;
    final api = await signedInApi({
      ...courseRoutes(detail: courseDetail(role: 'student')),
      ...liveTicketRoutes(),
      'GET /courses/c1/groups': (o) async => json({
        'groups': [
          g.group('g1', ++calls == 1 ? '第 01 組' : '第 07 組', [1, 2], staff: false),
        ],
        'ungrouped': null,
      }),
    }, me: meJson(id: 'u1', role: 'student', name: '學生1'));
    await bootApp(tester, api, location: '/courses/c1', settle: false);
    await pumpFrames(tester);
    api.live.last.open();
    await pumpFrames(tester);
    await tester.tap(key('my-group'));
    await pumpFrames(tester);
    expect(find.text('我的組別：第 01 組'), findsOneWidget);
    api.live.last.push('course.changed', data: {'course_id': 'c1', 'scope': 'groups'});
    await pumpFrames(tester);
    expect(find.text('我的組別：第 07 組'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('submissions: a student who joined appears in the list with no student event', (tester) async {
    var rows = [subJson('u1', 1, fileId: 'f9', gradedAt: null)];
    final api = await signedInApi({
      ...courseRoutes(),
      ...liveTicketRoutes(),
      'GET /courses/c1/assignments': (o) async => json({
        'results': [hwJson('h1')],
        'next_cursor': null,
      }),
      'GET /assignments/h1/submissions': (o) async => json({'results': rows, 'next_cursor': null}),
    });
    await bootApp(tester, api, location: '/courses/c1/assignments', size: const Size(1280, 900));
    await connectLive(tester, api);
    await tester.tap(key('hw-h1'));
    await tester.pumpAndSettle();
    expect(key('sub-u2'), findsNothing);
    rows = [...rows, subJson('u2', 2)];
    api.live.last.push('course.changed', data: _hint);
    await tester.pumpAndSettle();
    expect(key('sub-u2'), findsOneWidget);
    expect(key('sub-u1'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
