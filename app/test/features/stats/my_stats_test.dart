import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/attendance_fixtures.dart';
import '../../helpers/fake_api.dart';

Future<FakeApi> studentApi([Routes extra = const {}]) =>
    signedInApi({...attendanceRoutes(role: 'student'), ...extra}, me: meJson(id: 's1', role: 'student'));

Map<String, Object?> myStatsJson({int items = 20, int closed = 8}) => {
  'total_items': items,
  'answered': 16,
  'correct': 12,
  'answer_rate': items == 0 ? null : 0.8,
  'correct_rate': 0.75,
  'closed_sessions': closed,
  'on_time': 6,
  'late': 1,
  'absent': 1,
  'leave': 0,
  'attendance_rate': closed == 0 ? null : 0.875,
  'folders': [
    {'folder_id': 'f1', 'folder_name': '第一章', 'total_items': 12, 'answered': 12, 'correct': 9, 'answer_rate': 1, 'correct_rate': 0.75},
    {'folder_id': null, 'folder_name': null, 'total_items': 8, 'answered': 4, 'correct': 3, 'answer_rate': 0.5, 'correct_rate': 0.75},
  ],
};

final _opened = DateTime(2026, 11, 3, 8, 10).millisecondsSinceEpoch;

Map<String, Object?> myAttendanceJson() => {
  'summary': {'closed_sessions': 3, 'on_time': 1, 'late': 1, 'absent': 0, 'leave': 0, 'attendance_rate': 1},
  'results': [
    {
      'attendance_id': 'a3',
      'title': '',
      'mode': 'gps',
      'opened_at': _opened,
      'closed_at': _opened + 480000,
      'status': 'on_time',
      'leave_type': null,
      'checked_in_at': _opened + 60000,
    },
    {
      'attendance_id': 'a2',
      'title': '第二週',
      'mode': 'quick',
      'opened_at': _opened,
      'closed_at': _opened,
      'status': 'late',
      'leave_type': null,
      'checked_in_at': _opened,
    },
    {
      'attendance_id': 'a1',
      'title': '',
      'mode': 'manual',
      'opened_at': null,
      'closed_at': _opened,
      'status': null,
      'leave_type': null,
      'checked_in_at': null,
    },
  ],
};

void main() {
  testWidgets('who joined later: the attendance card counts out of the sheets since then, as its rate does', (tester) async {
    final api = await studentApi({
      'GET /courses/c1/me/stats': (o) async => json({...myStatsJson(closed: 11), 'attendance_rate': 0.875}),
    });
    await bootApp(tester, api, location: '/courses/c1/stats', settle: false);
    await tester.pumpAndSettle();
    expect(find.text('87.5%'), findsOneWidget);
    expect(find.text('8 次點名中出席 7 次'), findsOneWidget);
  });

  group('my statistics (S-GRD-01)', () {
    testWidgets('students get the stats tab with their own rates and chapters', (tester) async {
      final api = await studentApi({'GET /courses/c1/me/stats': (o) async => json(myStatsJson())});
      await bootApp(tester, api, location: '/courses/c1/stats', settle: false);
      await tester.pumpAndSettle();
      expect(find.text('紀錄'), findsWidgets); // stats sit behind the students' hub slot
      expect(find.text('僅教師與助教可使用此頁面'), findsNothing);
      expect(find.descendant(of: find.byKey(const ValueKey('my-stats-attendance')), matching: find.text('87.5%')), findsOneWidget);
      expect(find.text('8 次點名中出席 7 次'), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('my-stats-answer')), matching: find.text('80.0%')), findsOneWidget);
      expect(find.text('已作答 16 / 20 題'), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('my-stats-correct')), matching: find.text('75.0%')), findsOneWidget);
      // The page's vertical list, not the course contents strip under the title.
      await tester.scrollUntilVisible(find.byKey(const ValueKey('my-folder-none')), 200, scrollable: find.byType(Scrollable).last);
      expect(find.text('第一章'), findsOneWidget);
      expect(find.text('未分類'), findsOneWidget);
      expect(api.calls('GET', '/courses/c1/stats/summary'), isEmpty);
    });

    testWidgets('nothing closed yet: empty state', (tester) async {
      final api = await studentApi({'GET /courses/c1/me/stats': (o) async => json(myStatsJson(items: 0, closed: 0))});
      await bootApp(tester, api, location: '/courses/c1/stats', settle: false);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('my-stats-empty')), findsOneWidget);
    });

    testWidgets('history turned off by the teacher: a clear message', (tester) async {
      final api = await studentApi({'GET /courses/c1/me/stats': (o) async => FakeResponse.error(403, 'courses.errHistoryDisabled')});
      await bootApp(tester, api, location: '/courses/c1/stats', settle: false);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('history-disabled')), findsOneWidget);
      expect(find.text('教師已關閉這門課的個人紀錄查詢'), findsOneWidget);
    });

    testWidgets('other failures offer a retry', (tester) async {
      var n = 0;
      final api = await studentApi({
        'GET /courses/c1/me/stats': (o) async => ++n == 1 ? FakeResponse.error(500, 'common.errInternal') : json(myStatsJson()),
      });
      await bootApp(tester, api, location: '/courses/c1/stats', settle: false);
      await tester.pumpAndSettle();
      await tester.tap(find.text('重試').last);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('my-stats')), findsOneWidget);
    });
  });

  group('my attendance (S-ATT-03)', () {
    testWidgets('nothing open → my attendance: totals and every closed sheet', (tester) async {
      final api = await studentApi({'GET /courses/c1/me/attendance': (o) async => json(myAttendanceJson())});
      await bootApp(tester, api, location: '/courses/c1/attendance', settle: false);
      await connectLive(tester, api);
      await tester.tap(find.byKey(const ValueKey('my-attendance')));
      await tester.pumpAndSettle();
      expect(find.text('我的出缺席'), findsOneWidget);
      expect(find.text('出席率 100.0%'), findsOneWidget);
      // One of the three sheets was from before they were on the roster.
      expect(find.text('2 次點名中出席 2 次'), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('my-att-a3')), matching: find.text('準時')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('my-att-a3')), matching: find.text('GPS 點名')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('my-att-a2')), matching: find.text('第二週')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('my-att-a2')), matching: find.text('遲到')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('my-att-a1')), matching: find.text('當時不在名單上')), findsOneWidget);
    });

    testWidgets('while a sheet is open the history is still one tap away', (tester) async {
      final api = await studentApi({'GET /courses/c1/me/attendance': (o) async => json(myAttendanceJson())});
      await bootApp(tester, api, location: '/courses/c1/attendance', settle: false);
      await connectLive(tester, api, attendance: [liveSheet()]);
      expect(find.byKey(const ValueKey('check-in')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('my-attendance')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('my-attendance-totals')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('empty history', (tester) async {
      final api = await studentApi({
        'GET /courses/c1/me/attendance': (o) async => json({
          'summary': {'closed_sessions': 0, 'on_time': 0, 'late': 0, 'absent': 0, 'leave': 0, 'attendance_rate': null},
          'results': <Object>[],
        }),
      });
      await bootApp(tester, api, location: '/courses/c1/attendance/mine', settle: false);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('my-attendance-empty')), findsOneWidget);
    });

    testWidgets('history turned off: a clear message', (tester) async {
      final api = await studentApi({'GET /courses/c1/me/attendance': (o) async => FakeResponse.error(403, 'courses.errHistoryDisabled')});
      await bootApp(tester, api, location: '/courses/c1/attendance/mine', settle: false);
      await tester.pumpAndSettle();
      expect(find.text('教師已關閉這門課的個人紀錄查詢'), findsOneWidget);
    });
  });
}
