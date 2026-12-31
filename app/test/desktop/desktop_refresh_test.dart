// Ctrl+R / Cmd+R and F5 on the pages that cannot be pulled down (docs/02-SDD.md §22.83): the page in front is read
// again and what was typed, chosen or sorted stays.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/platform/desktop_shell.dart';

import '../features/questions/questions_test.dart' show SetBackend;
import '../features/roster/groups_test.dart' show staffGroups;
import '../features/roster/roster_test.dart' show member, rosterRoutes;
import '../features/stats/stats_test.dart' show statsRoutes, studentRow, summaryRow;
import '../helpers/activity_fixtures.dart';
import '../helpers/attendance_fixtures.dart';
import '../helpers/course_fixtures.dart';
import '../helpers/fake_api.dart';

final _desktop = TargetPlatformVariant({TargetPlatform.macOS, TargetPlatform.windows});
const _size = Size(1280, 900);

Finder _key(String k) => find.byKey(ValueKey(k));

void main() {
  bool refresh(ProviderContainer c) => c.read(desktopShellProvider)!.run(DesktopCommand.refresh);

  testWidgets('the question bank keeps the search, the folder and an unsaved question', (tester) async {
    var title = '力學一';
    final api = await signedInApi({
      ...activityRoutes(),
      'GET /courses/c1/folders': (o) async => json({
        'results': [
          {'id': 'f1', 'name': '第一章', 'sort': 0},
        ],
      }),
      'GET /courses/c1/activities': (o) async => json({
        'results': [activityRow(title: title), activityRow(id: 'q2', title: '熱學')],
        'next_cursor': null,
      }),
    });
    final c = await bootApp(tester, api, location: '/courses/c1/activities', size: _size);
    await tester.tap(_key('folder-filter'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('第一章').last);
    await tester.pumpAndSettle();
    await tester.tap(_key('activity-q1'));
    await tester.pumpAndSettle();
    await tester.enterText(_key('act-prompt'), '還沒存的題目');
    await tester.enterText(_key('bank-search'), '力學');
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();

    title = '力學二';
    final before = api.calls('GET', '/courses/c1/activities').length;
    expect(refresh(c), isTrue);
    await tester.pumpAndSettle();
    final calls = api.calls('GET', '/courses/c1/activities');
    expect(calls.length, before + 1);
    expect(calls.last.queryParameters['folder'], 'f1');
    expect(find.text('力學二'), findsOneWidget);
    expect(_key('activity-q2'), findsNothing, reason: 'the search still filters');
    expect(find.text('還沒存的題目'), findsOneWidget);
  }, variant: _desktop);

  testWidgets('the roster keeps the search over every page', (tester) async {
    final students = [for (var i = 1; i <= 60; i++) member(i)];
    final api = await signedInApi(rosterRoutes(students));
    final c = await bootApp(tester, api, location: '/courses/c1/roster', size: _size);
    await tester.enterText(_key('roster-search'), 'B55');
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
    students[54] = {...students[54], 'display_name': '改名了'};
    expect(refresh(c), isTrue);
    await tester.pumpAndSettle();
    expect(find.text('改名了'), findsOneWidget);
    expect(find.text('學生1'), findsNothing);
    expect(find.text('B55'), findsOneWidget);
  }, variant: _desktop);

  testWidgets('the roster is not read again while the seats are being put in order', (tester) async {
    final api = await signedInApi(rosterRoutes([member(1), member(2)]));
    final c = await bootApp(tester, api, location: '/courses/c1/roster', size: _size);
    await tester.tap(_key('roster-more'));
    await tester.pumpAndSettle();
    await tester.tap(_key('reorder-seats'));
    await tester.pumpAndSettle();
    final before = api.calls('GET', '/courses/c1/members').length;
    expect(refresh(c), isFalse);
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/courses/c1/members').length, before);
  }, variant: _desktop);

  testWidgets('the groups of the roster', (tester) async {
    final api = await signedInApi({
      ...rosterRoutes([member(1)]),
      'GET /courses/c1/groups': (o) async => json(staffGroups()),
    });
    final c = await bootApp(tester, api, location: '/courses/c1/roster', size: _size);
    await tester.tap(find.text('分組').last);
    await tester.pumpAndSettle();
    final before = api.calls('GET', '/courses/c1/groups').length;
    expect(refresh(c), isTrue);
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/courses/c1/groups').length, before + 1);
  }, variant: _desktop);

  testWidgets('the statistics: only the view shown is read, and its order stays', (tester) async {
    var absent = 3;
    final api = await signedInApi({
      ...statsRoutes(),
      'GET /courses/c1/stats/summary': (o) async => json({
        'closed_sessions': 4,
        'results': [summaryRow('u1', 1, onTime: 4), summaryRow('u2', 2, onTime: 1, absent: absent)],
        'next_cursor': null,
      }),
    });
    final c = await bootApp(tester, api, location: '/courses/c1/stats', size: _size);
    // Opened once: it stays behind the view in front.
    await tester.tap(_key('stats-tab-students'));
    await tester.pumpAndSettle();
    await tester.tap(_key('stats-tab-summary'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('未到'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('未到'));
    await tester.pumpAndSettle();
    double y(String uid) => tester.getTopLeft(_key('summary-$uid')).dy;
    expect(y('u2'), lessThan(y('u1')));

    absent = 7;
    final students = api.calls('GET', '/courses/c1/stats/students').length;
    expect(refresh(c), isTrue);
    await tester.pumpAndSettle();
    expect(find.text('7'), findsOneWidget);
    expect(y('u2'), lessThan(y('u1')));
    expect(api.calls('GET', '/courses/c1/stats/students').length, students);

    await tester.tap(_key('stats-tab-students'));
    await tester.pumpAndSettle();
    expect(refresh(c), isTrue);
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/courses/c1/stats/students').length, students + 1);
  }, variant: _desktop);

  testWidgets('statistics still being computed: the old rows stay until the new ones are ready', (tester) async {
    var computing = false;
    var correct = 4;
    final api = await signedInApi({
      ...statsRoutes(),
      'GET /courses/c1/stats/summary': (o) async => computing
          ? json({'status': 'computing', 'retry_after': 3}, 202)
          : json({
              'closed_sessions': 4,
              'results': [
                {...summaryRow('u1', 1, onTime: 4), ...studentRow('u1', 1, answered: 9, correct: correct)},
              ],
              'next_cursor': null,
            }),
    });
    final c = await bootApp(tester, api, location: '/courses/c1/stats', size: _size);
    computing = true;
    correct = 8;
    expect(refresh(c), isTrue);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(_key('summary-u1'), findsOneWidget);
    computing = false;
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
    expect(find.text('8'), findsOneWidget);
  }, variant: _desktop);

  // Every other page that shows what the server has, and the read it must make again.
  for (final (location, path, body) in <(String, String, Object)>[
    ('/courses/c1/attendance', '/courses/c1/attendance', {'results': <Object>[], 'next_cursor': null}),
    ('/courses/c1/attendance/summary', '/courses/c1/attendance/summary', {'closed_sessions': 0, 'results': <Object>[]}),
    ('/courses/c1/attendance/table', '/courses/c1/attendance/matrix', {'in_progress': false, 'sheets': <Object>[], 'students': <Object>[]}),
    ('/courses/c1/stats/alerts', '/courses/c1/alerts', {'results': <Object>[], 'counts': <String, int>{}}),
    ('/courses/c1/stats/early-warning', '/courses/c1/early-warning', {'enabled': true, 'week': 3, 'students': <Object>[]}),
    ('/courses/c1/stats/class-report', '/courses/c1/class-sessions', {'items': <Object>[]}),
    ('/courses/c1/stats/exports', '/courses/c1/exports', {'results': <Object>[], 'next_cursor': null}),
    ('/courses/c1/roster/tas', '/courses/c1/staff', {'results': <Object>[]}),
    ('/courses/c1/roster/enrolment', '/courses/c1/roster-freeze', {'frozen': null}),
    ('/notifications', '/notifications', {'results': <Object>[], 'next_cursor': null}),
  ]) {
    testWidgets('$location is read again', (tester) async {
      final api = await signedInApi({
        ...attendanceRoutes(),
        ...courseRoutes(),
        'GET /courses/c1/members': (o) async => json({'results': <Object>[], 'next_cursor': null}),
        'GET /courses/c1/roster-diffs': (o) async => json({'results': <Object>[]}),
        'GET $path': (o) async => json(body),
      });
      final c = await bootApp(tester, api, location: location, size: _size);
      final before = api.calls('GET', path).length;
      expect(before, greaterThan(0));
      expect(refresh(c), isTrue);
      await tester.pumpAndSettle();
      expect(api.calls('GET', path).length, greaterThan(before));
    }, variant: _desktop);
  }

  testWidgets('a set of my questions keeps the ticks for a course', (tester) async {
    final backend = SetBackend();
    final api = await signedInApi({
      ...courseRoutes(list: [courseSummary('c1', '行銷')]),
      ...backend.routes(),
    });
    final c = await bootApp(tester, api, location: '/questions/s1', size: _size);
    await tester.tap(_key('qset-choose'));
    await tester.pumpAndSettle();
    await tester.tap(_key('qset-pick-q1'));
    await tester.pumpAndSettle();
    backend.title = '期末複習';
    expect(refresh(c), isTrue);
    await tester.pumpAndSettle();
    expect(find.text('期末複習'), findsWidgets);
    expect(find.text('已選 1 題'), findsOneWidget);
  }, variant: _desktop);

  testWidgets('left alone: the course settings form', (tester) async {
    final api = await signedInApi({
      ...rosterRoutes([member(1)]),
    });
    final c = await bootApp(tester, api, location: '/courses/c1/settings', size: _size);
    expect(refresh(c), isFalse);
  }, variant: _desktop);
}
