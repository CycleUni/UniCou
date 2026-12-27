import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/routing/router.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/attendance_fixtures.dart';
import '../../helpers/fake_api.dart';
import 'stats_test.dart' show statsRoutes, studentRow, summaryRow;

const _large = Size(1280, 900);

Future<FakeLiveConnection> _connectCourse(WidgetTester tester, FakeApi api) async {
  await tester.pump();
  final conn = api.live.connections.lastWhere((c) => c.uri.path.contains('/courses/c1/'));
  conn.open();
  await tester.pump();
  conn.push(
    'snapshot',
    seq: 1,
    ts: DateTime.now().millisecondsSinceEpoch,
    data: {'server_now': 0, 'attendance': <Object>[], 'activities': <Object>[]},
  );
  await tester.pumpAndSettle();
  return conn;
}

void main() {
  testWidgets('stats views re-read once when next seen after an attendance sheet and an exam settle, with zero reads while hidden', (
    tester,
  ) async {
    var ended = false;
    final api = await signedInApi({
      ...attendanceRoutes(),
      ...statsRoutes(),
      'GET /courses/c1/stats/summary': (o) async => json(
        ended
            ? {
                'closed_sessions': 1,
                'results': [summaryRow('u1', 1, onTime: 1, attendanceRate: 1, answerRate: 1)..['total_items'] = 2],
                'next_cursor': null,
              }
            : {
                'closed_sessions': 0,
                'results': [summaryRow('u1', 1)..['total_items'] = 0],
                'next_cursor': null,
              },
      ),
      'GET /courses/c1/stats/students': (o) async => json(
        ended
            ? {
                'results': [studentRow('u1', 1, items: 2, answered: 2, correct: 2, answerRate: 1, correctRate: 1)],
                'next_cursor': null,
              }
            : {
                'results': [studentRow('u1', 1, items: 0)],
                'next_cursor': null,
              },
      ),
      'GET /courses/c1/stats/folders': (o) async => json(
        ended
            ? {
                'roster_count': 1,
                'results': [
                  {
                    'folder_id': 'f1',
                    'folder_name': '第一章',
                    'activities': 1,
                    'items': 2,
                    'responses': 2,
                    'answer_rate': 1,
                    'correct_rate': 1,
                  },
                ],
              }
            : {'roster_count': 1, 'results': <Object>[]},
      ),
    });

    final c = await bootApp(tester, api, location: '/courses/c1/stats', size: _large);
    final conn = await _connectCourse(tester, api);
    expect(find.byKey(const ValueKey('stats-summary-empty')), findsOneWidget);
    expect(find.text('尚無已結束的題目或點名'), findsOneWidget);

    // Open the other two stats sub-tabs while still empty, then return to summary.
    await tester.tap(find.byKey(const ValueKey('stats-tab-students')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('stats-students-empty')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('stats-tab-folders')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('stats-folders-empty')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('stats-tab-summary')));
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/courses/c1/stats/summary'), hasLength(1));
    expect(api.calls('GET', '/courses/c1/stats/students'), hasLength(1));
    expect(api.calls('GET', '/courses/c1/stats/folders'), hasLength(1));

    // Switch to attendance tab; end an attendance sheet and an exam while stats is hidden.
    c.read(routerProvider).go('/courses/c1/attendance');
    await tester.pumpAndSettle();
    ended = true;
    conn
      ..push('attendance.opened', seq: 2, data: liveSheet(id: 'a1'))
      ..push('attendance.settled', seq: 3, data: {'attendance_id': 'a1'})
      ..push(
        'activity.opened',
        seq: 4,
        data: liveActivity(id: 'x1', kind: 'exam'),
      )
      ..push('activity.settled', seq: 5, data: {'activity_id': 'x1', 'run_no': 1, 'response_count': 1});
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/courses/c1/stats/summary'), hasLength(1), reason: 'no request while stats tab is hidden');
    expect(api.calls('GET', '/courses/c1/stats/students'), hasLength(1));
    expect(api.calls('GET', '/courses/c1/stats/folders'), hasLength(1));

    // Return to stats: summary reads once now; hidden sub-tabs wait until selected.
    c.read(routerProvider).go('/courses/c1/stats');
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/courses/c1/stats/summary'), hasLength(2));
    expect(api.calls('GET', '/courses/c1/stats/students'), hasLength(1));
    expect(api.calls('GET', '/courses/c1/stats/folders'), hasLength(1));
    expect(find.byKey(const ValueKey('stats-summary-empty')), findsNothing);
    expect(find.byKey(const ValueKey('stats-summary-table')), findsOneWidget);
    expect(find.text('共 1 次點名（只計已結束的點名單）'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('stats-tab-students')));
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/courses/c1/stats/students'), hasLength(2));
    expect(find.byKey(const ValueKey('stats-students-table')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('stats-tab-folders')));
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/courses/c1/stats/folders'), hasLength(2));
    expect(find.byKey(const ValueKey('stats-folders-table')), findsOneWidget);

    // Switching away and back again with nothing new adds no request.
    c.read(routerProvider).go('/courses/c1/attendance');
    await tester.pumpAndSettle();
    c.read(routerProvider).go('/courses/c1/stats');
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/courses/c1/stats/summary'), hasLength(2));
    expect(api.calls('GET', '/courses/c1/stats/students'), hasLength(2));
    expect(api.calls('GET', '/courses/c1/stats/folders'), hasLength(2));
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('opening a sheet or exam without settling does not re-read stats', (tester) async {
    final api = await signedInApi({...attendanceRoutes(), ...statsRoutes()});
    final c = await bootApp(tester, api, location: '/courses/c1/stats', size: _large);
    final conn = await _connectCourse(tester, api);
    expect(api.calls('GET', '/courses/c1/stats/summary'), hasLength(1));

    c.read(routerProvider).go('/courses/c1/attendance');
    await tester.pumpAndSettle();
    conn
      ..push('attendance.opened', seq: 2, data: liveSheet(id: 'a1'))
      ..push(
        'activity.opened',
        seq: 3,
        data: liveActivity(id: 'x1', kind: 'exam'),
      );
    await tester.pumpAndSettle();

    c.read(routerProvider).go('/courses/c1/stats');
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/courses/c1/stats/summary'), hasLength(1));
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('settling while stats is visible refreshes the empty view in place', (tester) async {
    var ended = false;
    final api = await signedInApi({
      ...statsRoutes(),
      'GET /courses/c1/stats/summary': (o) async => json(
        ended
            ? {
                'closed_sessions': 1,
                'results': [summaryRow('u1', 1, onTime: 1, attendanceRate: 1)],
                'next_cursor': null,
              }
            : {
                'closed_sessions': 0,
                'results': [summaryRow('u1', 1)..['total_items'] = 0],
                'next_cursor': null,
              },
      ),
    });

    await bootApp(tester, api, location: '/courses/c1/stats', size: _large);
    final conn = await _connectCourse(tester, api);
    expect(find.byKey(const ValueKey('stats-summary-empty')), findsOneWidget);

    ended = true;
    conn.push('attendance.settled', seq: 2, data: {'attendance_id': 'a1'});
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('stats-summary-table')), findsOneWidget);
    expect(api.calls('GET', '/courses/c1/stats/summary'), hasLength(2));
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });
}
