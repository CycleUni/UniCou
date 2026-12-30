import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/routing/router.dart';
import 'package:unicou_app/features/stats/stats_controller.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import 'package:unicou_app/shared/widgets/action_bar.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

Map<String, Object?> studentRow(
  String uid,
  int seat, {
  int items = 10,
  int answered = 0,
  int correct = 0,
  double? answerRate,
  double? correctRate,
}) => {
  'user_id': uid,
  'display_name': '學生$uid',
  'student_no': 'B$uid',
  'seat_no': seat,
  'total_items': items,
  'answered': answered,
  'correct': correct,
  'answer_rate': answerRate,
  'correct_rate': correctRate,
};

Map<String, Object?> summaryRow(String uid, int seat, {int onTime = 0, int absent = 0, double? attendanceRate, double? answerRate}) => {
  ...studentRow(uid, seat, answerRate: answerRate),
  'on_time': onTime,
  'late': 0,
  'absent': absent,
  'leave': 0,
  'attendance_rate': attendanceRate,
};

Routes statsRoutes({Map<String, Object?>? summary, List<Map<String, Object?>> folders = const []}) => {
  ...courseRoutes(),
  'GET /courses/c1/folders': (o) async => json({'results': folders}),
  'GET /courses/c1/stats/summary': (o) async => json(
    summary ??
        {
          'closed_sessions': 4,
          'results': [
            summaryRow('u1', 1, onTime: 4, attendanceRate: 1, answerRate: 0.5),
            summaryRow('u2', 2, onTime: 1, absent: 3, attendanceRate: 0.25),
          ],
          'next_cursor': null,
        },
  ),
  'GET /courses/c1/stats/students': (o) async => json({
    'results': [studentRow('u1', 1, answered: 5, correct: 4, answerRate: 0.5, correctRate: 0.8)],
    'next_cursor': null,
  }),
  'GET /courses/c1/stats/folders': (o) async => json({
    'roster_count': 30,
    'results': [
      {'folder_id': 'f1', 'folder_name': '第一章', 'activities': 2, 'items': 4, 'responses': 100, 'answer_rate': 0.8333, 'correct_rate': 0.6},
      {'folder_id': null, 'folder_name': null, 'activities': 1, 'items': 1, 'responses': 0, 'answer_rate': 0, 'correct_rate': null},
    ],
  }),
};

const _large = Size(1280, 900);

void main() {
  testWidgets('grade summary: rows with rates, sortable, closed-only note', (tester) async {
    final api = await signedInApi(statsRoutes());
    await bootApp(tester, api, location: '/courses/c1/stats', size: _large);
    expect(find.byKey(const ValueKey('stats-summary-table')), findsOneWidget);
    expect(find.text('共 4 次點名（只計已結束的點名單）'), findsOneWidget);
    expect(find.text('100.0%'), findsOneWidget);
    expect(find.text('25.0%'), findsOneWidget);
    expect(find.text('—'), findsWidgets); // u2 has no answer rate
    expect(find.textContaining('只計入已結束的題目與點名'), findsOneWidget);
    expect(api.calls('GET', '/courses/c1/stats/summary').single.queryParameters['limit'], 100);

    double y(String uid) => tester.getTopLeft(find.byKey(ValueKey('summary-$uid'))).dy;
    expect(y('u1'), lessThan(y('u2')));
    // absences ascending, then descending: u2 (3 absences) first.
    await tester.tap(find.text('未到'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('未到'));
    await tester.pumpAndSettle();
    expect(y('u2'), lessThan(y('u1')));
    // attendance rate ascending: u2 (25%) first.
    await tester.tap(find.text('出席率'));
    await tester.pumpAndSettle();
    expect(y('u2'), lessThan(y('u1')));
  });

  testWidgets('on a wide window the export button is as wide as its text and sits beside the other pages', (tester) async {
    final api = await signedInApi(statsRoutes());
    await bootApp(tester, api, location: '/courses/c1/stats', size: _large);
    final export = tester.getRect(find.byKey(const ValueKey('stats-exports')));
    expect(export.width, lessThan(240));
    expect(tester.getRect(find.byKey(const ValueKey('stats-attendance'))).top, export.top);
  });

  testWidgets('loading skeleton, then data', (tester) async {
    final gate = Completer<void>();
    final routes = statsRoutes();
    final inner = routes['GET /courses/c1/stats/summary']!;
    final api = await signedInApi({
      ...routes,
      'GET /courses/c1/stats/summary': (o) async {
        await gate.future;
        return inner(o);
      },
    });
    await bootApp(tester, api, location: '/courses/c1/stats', size: _large, settle: false);
    expect(find.byKey(const ValueKey('skeleton')), findsOneWidget);
    gate.complete();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('stats-summary-table')), findsOneWidget);
  });

  testWidgets('empty before anything has closed', (tester) async {
    final api = await signedInApi(
      statsRoutes(
        summary: {
          'closed_sessions': 0,
          'results': [summaryRow('u1', 1)..['total_items'] = 0],
          'next_cursor': null,
        },
      ),
    );
    await bootApp(tester, api, location: '/courses/c1/stats', size: _large);
    expect(find.byKey(const ValueKey('stats-summary-empty')), findsOneWidget);
    expect(find.text('尚無已結束的題目或點名'), findsOneWidget);
  });

  testWidgets('error with retry', (tester) async {
    var fail = true;
    final routes = statsRoutes();
    final ok = routes['GET /courses/c1/stats/summary']!;
    final api = await signedInApi({
      ...routes,
      'GET /courses/c1/stats/summary': (o) async => fail ? FakeResponse.error(500, 'common.errInternal') : ok(o),
    });
    await bootApp(tester, api, location: '/courses/c1/stats', size: _large);
    expect(find.text('系統發生錯誤，請稍後再試'), findsOneWidget);
    fail = false;
    await tester.tap(find.text('重試'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('stats-summary-table')), findsOneWidget);
  });

  testWidgets('large course: 202 computing, polls after retry_after, or refresh now', (tester) async {
    var computing = 2;
    final routes = statsRoutes();
    final ok = routes['GET /courses/c1/stats/summary']!;
    final api = await signedInApi({
      ...routes,
      'GET /courses/c1/stats/summary': (o) async {
        if (computing-- > 0) return const FakeResponse(202, {'status': 'computing', 'retry_after': 5}, {'retry-after': '5'});
        return ok(o);
      },
    });
    await bootApp(tester, api, location: '/courses/c1/stats', size: _large);
    expect(find.byKey(const ValueKey('stats-computing')), findsOneWidget);
    expect(find.text('5 秒後自動重新整理'), findsOneWidget);

    // Automatic poll after 5 s: still computing.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/courses/c1/stats/summary'), hasLength(2));
    expect(find.byKey(const ValueKey('stats-computing')), findsOneWidget);

    // Manual refresh: ready.
    await tester.tap(find.byKey(const ValueKey('stats-refresh')));
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/courses/c1/stats/summary'), hasLength(3));
    expect(find.byKey(const ValueKey('stats-summary-table')), findsOneWidget);

    // The cancelled timer does not fire again.
    await tester.pump(const Duration(seconds: 10));
    expect(api.calls('GET', '/courses/c1/stats/summary'), hasLength(3));
  });

  testWidgets('still computing after many polls: they slow down and end, the button stays', (tester) async {
    final api = await signedInApi({
      ...statsRoutes(),
      'GET /courses/c1/stats/summary': (o) async =>
          const FakeResponse(202, {'status': 'computing', 'retry_after': 1}, {'retry-after': '1'}),
    });
    await bootApp(tester, api, location: '/courses/c1/stats', size: _large);
    int reads() => api.calls('GET', '/courses/c1/stats/summary').length;
    await tester.pump(const Duration(seconds: 2));
    expect(reads(), 1, reason: 'never faster than statsMinPoll');
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(seconds: 10));
    }
    expect(reads(), statsMaxPolls);
    expect(find.text('已停止自動更新'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('stats-refresh')));
    await tester.pump(const Duration(milliseconds: 100));
    expect(reads(), statsMaxPolls + 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('every page is loaded (sorting sees all rows)', (tester) async {
    final api = await signedInApi({
      ...statsRoutes(),
      'GET /courses/c1/stats/summary': (o) async => o.queryParameters['cursor'] == null
          ? json({
              'closed_sessions': 1,
              'results': [summaryRow('u1', 1, onTime: 1)],
              'next_cursor': 'p2',
            })
          : json({
              'closed_sessions': 1,
              'results': [summaryRow('u2', 2)],
              'next_cursor': null,
            }),
    });
    await bootApp(tester, api, location: '/courses/c1/stats', size: _large);
    expect(find.byKey(const ValueKey('summary-u1')), findsOneWidget);
    expect(find.byKey(const ValueKey('summary-u2')), findsOneWidget);
    expect(api.calls('GET', '/courses/c1/stats/summary').last.queryParameters['cursor'], 'p2');
  });

  testWidgets('students: chapter filter reloads with ?folder=', (tester) async {
    final api = await signedInApi(
      statsRoutes(
        folders: [
          {'id': 'f1', 'name': '第一章', 'sort': 1},
        ],
      ),
    );
    await bootApp(tester, api, location: '/courses/c1/stats', size: _large);
    await tester.tap(find.byKey(const ValueKey('stats-tab-students')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('stats-students-table')), findsOneWidget);
    expect(find.text('80.0%'), findsOneWidget);
    expect(api.calls('GET', '/courses/c1/stats/students').single.queryParameters.containsKey('folder'), isFalse);

    await tester.tap(find.byKey(const ValueKey('stats-folder')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('第一章').last);
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/courses/c1/stats/students').last.queryParameters['folder'], 'f1');
    expect(find.byKey(const ValueKey('stats-students-table')), findsOneWidget);
  });

  testWidgets('a short window: the tools scroll away with the table, and each view keeps its place', (tester) async {
    final api = await signedInApi({
      ...statsRoutes(),
      'GET /courses/c1/stats/students': (o) async => json({
        'results': [for (var i = 1; i <= 30; i++) studentRow('u$i', i, answered: 1)],
        'next_cursor': null,
      }),
    });
    await bootApp(tester, api, location: '/courses/c1/stats', size: const Size(390, 500));
    final students = find.byKey(const ValueKey('stats-tab-students'));
    await tester.ensureVisible(students);
    await tester.pumpAndSettle();
    await tester.tap(students);
    await tester.pumpAndSettle();
    ScrollPosition page() => tester
        .state<ScrollableState>(
          find
              .descendant(
                of: find.ancestor(of: students, matching: find.byType(CustomScrollView)),
                matching: find.byType(Scrollable),
              )
              .first,
        )
        .position;
    final end = page();
    for (var i = 0; i < 3; i++) {
      end.jumpTo(end.maxScrollExtent);
      await tester.pump();
    }
    expect(find.byKey(const ValueKey('student-u30')).hitTestable(), findsOneWidget);
    expect(students.hitTestable(), findsNothing);
    end.jumpTo(180);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('stats-tab-summary')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(students);
    await tester.pumpAndSettle();
    await tester.tap(students);
    await tester.pumpAndSettle();
    expect(page().pixels, 180);
  });

  testWidgets('students: chapter without closed activities is empty', (tester) async {
    final api = await signedInApi({
      ...statsRoutes(),
      'GET /courses/c1/stats/students': (o) async => json({
        'results': [studentRow('u1', 1, items: 0)],
        'next_cursor': null,
      }),
    });
    await bootApp(tester, api, location: '/courses/c1/stats', size: _large);
    await tester.tap(find.byKey(const ValueKey('stats-tab-students')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('stats-students-empty')), findsOneWidget);
  });

  testWidgets('chapters: per-folder rates, unfiled row, roster size; sort by answer rate', (tester) async {
    final api = await signedInApi(statsRoutes());
    await bootApp(tester, api, location: '/courses/c1/stats', size: _large);
    await tester.tap(find.byKey(const ValueKey('stats-tab-folders')));
    await tester.pumpAndSettle();
    expect(find.text('全班 30 人'), findsOneWidget);
    expect(find.text('83.3%'), findsOneWidget);
    expect(find.text('未分類'), findsOneWidget);
    double y(String id) => tester.getTopLeft(find.byKey(ValueKey('folder-$id'))).dy;
    expect(y('f1'), lessThan(y('none')));
    await tester.tap(find.descendant(of: find.byKey(const ValueKey('stats-folders-table')), matching: find.text('作答率')));
    await tester.pumpAndSettle();
    expect(y('none'), lessThan(y('f1')));
  });

  testWidgets('?view=grades opens the grades, and leaving them brings the statistics back', (tester) async {
    final api = await signedInApi(statsRoutes());
    final c = await bootApp(tester, api, location: '/courses/c1/stats?view=grades', size: _large);
    String address() => '${c.read(routerProvider).routerDelegate.currentConfiguration.uri}';
    int selected() => tester.widget<USegmented<int>>(find.byType(USegmented<int>).first).selected;
    String? title() => tester.widget<Text>(find.byKey(const ValueKey('course-title')).first).data;
    expect((selected(), title()), (3, '平時成績'));
    expect(api.calls('GET', '/courses/c1/stats/summary'), isEmpty);

    // Another entry of the list while the tab stays alive.
    c.read(routerProvider).go('/courses/c1/hub');
    await tester.pumpAndSettle();
    c.read(routerProvider).go('/courses/c1/stats');
    await tester.pumpAndSettle();
    expect((selected(), title()), (0, '作答統計'));

    // The segments move the address between the two.
    await tester.tap(find.byKey(const ValueKey('stats-tab-grades')));
    await tester.pumpAndSettle();
    expect((selected(), title(), address()), (3, '平時成績', '/courses/c1/stats?view=grades'));
    await tester.tap(find.byKey(const ValueKey('stats-tab-students')));
    await tester.pumpAndSettle();
    expect((selected(), title(), address()), (1, '作答統計', '/courses/c1/stats'));
  });

  testWidgets('links: attendance summary (T-GRD-03) and exports', (tester) async {
    final api = await signedInApi({
      ...statsRoutes(),
      'GET /courses/c1/attendance/summary': (o) async => json({'closed_sessions': 0, 'results': <Object>[]}),
      'GET /courses/c1/exports': (o) async => json({'results': <Object>[], 'next_cursor': null}),
    });
    await bootApp(tester, api, location: '/courses/c1/stats', size: _large);
    await tester.tap(find.byKey(const ValueKey('stats-attendance')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('summary-empty')), findsOneWidget);

    // The pushed page's own back button (not the shell's back-to-courses).
    await tester.tap(find.byWidgetPredicate((w) => w is UBackButton && w.key == null));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('stats-exports')));
    await tester.pumpAndSettle();
    expect(find.text('匯出與下載紀錄'), findsOneWidget);
    expect(find.byKey(const ValueKey('exports-empty')), findsOneWidget);
  });

  testWidgets('page links sit in their own action bar above the data tabs, on wide and narrow windows', (tester) async {
    final api = await signedInApi({...statsRoutes()});
    for (final size in [_large, const Size(390, 844)]) {
      await bootApp(tester, api, location: '/courses/c1/stats', size: size);
      final links = ['stats-attendance', 'stats-alerts', 'stats-exports'];
      final tabsTop = tester.getTopLeft(find.byKey(const ValueKey('stats-tab-summary'))).dy;
      for (final k in links) {
        expect(find.descendant(of: find.byType(ActionBar), matching: find.byKey(ValueKey(k))), findsOneWidget);
        expect(tester.getBottomLeft(find.byKey(ValueKey(k))).dy, lessThan(tabsTop));
      }
      expect(find.descendant(of: find.byType(ActionBar), matching: find.byKey(const ValueKey('stats-tab-summary'))), findsNothing);
      await tester.pumpWidget(const SizedBox());
    }
  });
}
