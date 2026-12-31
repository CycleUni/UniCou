import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/realtime/course_changed.dart';
import 'package:unicou_app/features/attendance/attendance_table_page.dart' show attendanceTableMinInterval;
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/attendance_fixtures.dart';
import '../../helpers/fake_api.dart';
import 'records_test.dart' show summaryRow;

const _matrix = '/courses/c1/attendance/matrix';
const _page = '/courses/c1/attendance/table';

int _at(int day, [int hour = 8]) => DateTime.utc(2026, 9, day, hour - 8).millisecondsSinceEpoch;

/// [n] sheets s0… on successive days, the last of them named.
List<Map<String, Object?>> _term(int n) => [
  for (var i = 0; i < n; i++) matrixSheet('s$i', title: i == n - 1 ? '期中考' : '', openedAt: _at(1 + i)),
];

Finder _cell(String uid, String sheet) => find.byKey(ValueKey('table-cell-$uid-$sheet'));
Finder _student(String uid) => find.byKey(ValueKey('table-student-$uid'));

late ProviderContainer app;

Future<FakeApi> _open(WidgetTester tester, Map<String, dynamic> body, {Size size = const Size(1280, 900), Routes more = const {}}) async {
  final api = await signedInApi({...attendanceRoutes(), _get: (o) async => json(body), ...more});
  app = await bootApp(tester, api, location: _page, size: size);
  await tester.pumpAndSettle();
  return api;
}

const _get = 'GET $_matrix';

void main() {
  testWidgets('every student by every closed sheet, the words, the totals and a dash for who was not on the roster', (tester) async {
    await _open(
      tester,
      matrixJson(_term(5), {
        'u1': ['on_time', 'late', 'absent', 'leave', 'on_time'],
        'u2': [null, null, 'on_time', 'on_time', 'absent'],
      }),
    );
    for (final (sheet, word) in [('s0', '準時'), ('s1', '遲到'), ('s2', '未到'), ('s3', '請假')]) {
      expect(find.descendant(of: _cell('u1', sheet), matching: find.text(word)), findsOneWidget);
    }
    expect(find.descendant(of: _cell('u2', 's0'), matching: find.text('—')), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const ValueKey('table-total-u1-on_time'))).data, '2');
    expect(tester.widget<Text>(find.byKey(const ValueKey('table-total-u2-absent'))).data, '1');
    // Out of the three sheets u2 was on the roster of.
    expect(tester.widget<Text>(find.byKey(const ValueKey('table-total-u1-rate'))).data, '60.0%');
    expect(tester.widget<Text>(find.byKey(const ValueKey('table-total-u2-rate'))).data, '66.7%');
    // A sheet without a name of its own is called by its day; the one with a name has both.
    expect(find.text('09-01'), findsOneWidget);
    expect(find.text('期中考'), findsOneWidget);
    expect(find.text('09-05'), findsOneWidget);
    expect(find.text('1 · Bu1'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('attendance-table-legend')), matching: find.text('不在名單')), findsOneWidget);
    expect(find.byKey(const ValueKey('attendance-table-live')), findsNothing);
  });

  testWidgets('a screen reader hears student, sheet and status in full; a cell and a heading are buttons', (tester) async {
    final semantics = tester.ensureSemantics();
    await _open(
      tester,
      matrixJson(_term(3), {
        'u1': ['on_time', null, 'absent'],
        'u2': [null, null, null],
      }),
    );
    final mark = find.semantics.byLabel('學生u1，期中考 2026-09-03 08:00，未到');
    expect(mark, findsOne);
    expect(mark.evaluate().single.getSemanticsData().flagsCollection.isButton, isTrue);
    expect(find.semantics.byLabel('學生u1，2026-09-02 08:00，不在名單'), findsOne);
    expect(find.semantics.byLabel('期中考 2026-09-03 08:00'), findsOne);
    expect(find.semantics.byLabel('學生u1，準時 1 次'), findsOne);
    expect(find.semantics.byLabel('學生u1，出席率，50.0%'), findsOne);
    expect(find.semantics.byLabel('學生u2，出席率，尚無點名紀錄'), findsOne);
    tester.semantics.performAction(mark, SemanticsAction.tap);
    await tester.pumpAndSettle();
    expect(topPath(app), '/courses/c1/attendance/s2');
    semantics.dispose();
  });

  testWidgets('a cell opens its sheet, and so does its heading; a total opens nothing', (tester) async {
    await _open(
      tester,
      matrixJson(
        [matrixSheet('s0', openedAt: _at(1)), matrixSheet('s1', mode: 'gps', openedAt: _at(2))],
        {
          'u1': ['on_time', 'late'],
        },
      ),
      more: {
        for (final id in ['s0', 's1']) ...{
          'GET /attendance/$id': (o) async => json(sheetJson(id: id)),
          'GET /attendance/$id/records': (o) async =>
              json({'results': <Object>[], 'next_cursor': null, 'phase': 'closed', 'counts': null, 'source': 'd1'}),
        },
      },
    );
    await tester.tap(find.byKey(const ValueKey('table-total-u1-late')));
    await tester.pumpAndSettle();
    expect(topPath(app), _page);
    await tester.tap(_cell('u1', 's1'));
    await tester.pumpAndSettle();
    expect(topPath(app), startsWith('/courses/c1/attendance/s1'));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('09-01'));
    await tester.pumpAndSettle();
    expect(topPath(app), '/courses/c1/attendance/s0');
  });

  testWidgets('a large class: opens at the newest, builds only what shows, names and headings stay while scrolling both ways', (
    tester,
  ) async {
    await _open(
      tester,
      matrixJson(_term(28), {
        for (var i = 0; i < 1000; i++) 'u$i': [for (var s = 0; s < 28; s++) s.isEven ? 'on_time' : 'absent'],
      }),
      size: const Size(390, 844),
    );
    // An answer this large is decoded in an isolate, in real time.
    for (var i = 0; i < 50 && _student('u0').evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();
    }
    expect(tester.takeException(), isNull);
    expect(_cell('u0', 's27').hitTestable(), findsOneWidget);
    expect(_cell('u0', 's0'), findsNothing);
    expect(
      find
          .byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('table-cell-'))
          .evaluate()
          .length,
      lessThan(200),
    );

    final name = tester.getTopLeft(_student('u0'));
    final cell = tester.getTopLeft(_cell('u0', 's27'));
    await tester.drag(_cell('u0', 's27'), const Offset(120, 0));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(_student('u0')), name);
    expect(tester.getTopLeft(_cell('u0', 's27')).dx, greaterThan(cell.dx + 60));

    await tester.drag(_cell('u0', 's26'), const Offset(-120, 0));
    await tester.pumpAndSettle();
    await tester.drag(_student('u3'), const Offset(0, -400));
    await tester.pumpAndSettle();
    final heading = tester.getTopLeft(find.text('學生')).dy;
    await tester.fling(_student('u12'), const Offset(0, -600), 4000);
    await tester.pumpAndSettle();
    expect(_student('u0'), findsNothing);
    expect(tester.getTopLeft(find.text('學生')).dy, heading);
    expect(find.text('期中考').hitTestable(), findsOneWidget);
  });

  testWidgets('keyboard: one stop, arrows move and scroll the table, Enter opens', (tester) async {
    await _open(
      tester,
      matrixJson(_term(28), {
        for (var i = 0; i < 60; i++) 'u$i': [for (var s = 0; s < 28; s++) 'on_time'],
      }),
    );
    await tester.tap(find.byKey(const ValueKey('attendance-table-search')));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    await tester.pumpAndSettle();
    expect(_cell('u0', 's0').hitTestable(), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    for (var i = 0; i < 30; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    }
    await tester.pumpAndSettle();
    expect(_cell('u30', 's1').hitTestable(), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(topPath(app), '/courses/c1/attendance/s1');
  });

  testWidgets('desktop: a bar under the table scrolls it sideways, only when columns are cut off', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      final students = {
        for (var i = 0; i < 3; i++) 'u$i': [for (var s = 0; s < 28; s++) 'on_time'],
      };
      await _open(tester, matrixJson(_term(28), students));
      final bar = find.byKey(const ValueKey('table-scrollbar'));
      expect(bar, findsOneWidget);
      await tester.drag(bar, const Offset(-900, 0), kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(_cell('u0', 's0').hitTestable(), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await _open(
        tester,
        matrixJson(_term(2), {
          'u0': ['late', 'late'],
        }),
      );
      expect(bar, findsNothing);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('search by name or number; none found can be cleared', (tester) async {
    await _open(
      tester,
      matrixJson(_term(1), {
        'u1': ['on_time'],
        'x2': ['late'],
      }),
    );
    final search = find.byKey(const ValueKey('attendance-table-search'));
    await tester.enterText(search, 'bX2');
    await tester.pumpAndSettle();
    expect(_student('u1'), findsNothing);
    expect(_student('x2'), findsOneWidget);
    await tester.enterText(search, '學生u1');
    await tester.pumpAndSettle();
    expect(_student('u1'), findsOneWidget);
    expect(_student('x2'), findsNothing);
    await tester.enterText(search, 'nobody');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('attendance-table-no-match')), findsOneWidget);
    await tester.tap(find.text('清除搜尋與篩選'));
    await tester.pumpAndSettle();
    expect(_student('u1'), findsOneWidget);
    expect(_student('x2'), findsOneWidget);
  });

  testWidgets('no closed sheet, no students; the note while something runs is there with either', (tester) async {
    await _open(tester, matrixJson(const [], {'u1': []}, inProgress: true));
    expect(find.byKey(const ValueKey('attendance-table-empty')), findsOneWidget);
    expect(find.byKey(const ValueKey('attendance-table-live')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await _open(tester, matrixJson(_term(1), const {}));
    expect(find.byKey(const ValueKey('attendance-table-no-students')), findsOneWidget);
    expect(find.byKey(const ValueKey('attendance-table-live')), findsNothing);
  });

  testWidgets('a sheet without an opening time shows its name, or its kind', (tester) async {
    await _open(
      tester,
      matrixJson(
        [matrixSheet('s0', title: '補點'), matrixSheet('s1', mode: 'manual')],
        {
          'u1': ['on_time', 'late'],
        },
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('補點'), findsOneWidget);
    expect(find.text('人工點名'), findsOneWidget);
  });

  testWidgets('read again on a hint about attendance and when something settles, not on others', (tester) async {
    final api = await _open(
      tester,
      matrixJson(_term(1), {
        'u1': ['on_time'],
      }),
    );
    await connectLive(tester, api);
    int reads() => api.calls('GET', _matrix).length;
    final before = reads();
    void hint(String scope) => api.live.last.push('course.changed', data: {'course_id': 'c1', 'scope': scope});
    hint('groups');
    await tester.pumpAndSettle();
    expect(reads(), before);
    hint('attendance');
    await tester.pumpAndSettle();
    expect(reads(), before + 1);
    api.live.last.push('attendance.settled', data: {'attendance_id': 'a1', 'record_count': 1});
    await tester.pumpAndSettle();
    expect(reads(), before + 2);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a later read that fails leaves the table there and says so; trying again clears it', (tester) async {
    var down = false;
    final body = matrixJson(_term(1), {
      'u1': ['on_time'],
    });
    final api = await _open(tester, body, more: {_get: (o) async => down ? FakeResponse.error(503, 'common.errUnavailable') : json(body)});
    await connectLive(tester, api);
    const stale = ValueKey('attendance-table-stale');
    down = true;
    api.live.last.push('course.changed', data: {'course_id': 'c1', 'scope': 'attendance'});
    await tester.pumpAndSettle();
    expect(_cell('u1', 's0'), findsOneWidget);
    expect(find.byKey(stale), findsOneWidget);
    down = false;
    await tester.tap(find.descendant(of: find.byKey(stale), matching: find.text('重試')));
    await tester.pumpAndSettle();
    expect(_cell('u1', 's0'), findsOneWidget);
    expect(find.byKey(stale), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a burst of hints costs one read per interval', (tester) async {
    final saved = liveMinInterval;
    liveMinInterval = (d) => d;
    addTearDown(() => liveMinInterval = saved);
    final api = await _open(
      tester,
      matrixJson(_term(1), {
        'u1': ['on_time'],
      }),
    );
    await connectLive(tester, api);
    int reads() => api.calls('GET', _matrix).length;
    final before = reads();
    for (var i = 0; i < 5; i++) {
      api.live.last.push('course.changed', data: {'course_id': 'c1', 'scope': 'attendance'});
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(reads(), before + 1);
    await tester.pump(attendanceTableMinInterval);
    await tester.pumpAndSettle();
    expect(reads(), before + 2);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(attendanceTableMinInterval);
  });

  testWidgets('download as CSV; Excel goes to the exports page with attendance and Excel chosen', (tester) async {
    final api = await _open(
      tester,
      matrixJson(_term(1), {
        'u1': ['on_time'],
      }),
      more: {
        'GET /courses/c1/attendance/export': (o) async => const FakeResponse(200, null, {}, [1, 2, 3]),
        'GET /courses/c1/exports': (o) async => json({'results': <Object>[], 'next_cursor': null}),
      },
    );
    await tester.tap(find.byKey(const ValueKey('attendance-table-export')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('export-csv')));
    await tester.pumpAndSettle();
    expect(api.saved.single.name, 'attendance-c1.csv');
    await tester.tap(find.byKey(const ValueKey('attendance-table-export')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('export-excel')));
    await tester.pumpAndSettle();
    expect(topPath(app), startsWith('/courses/c1/stats/exports'));
    expect(tester.widget<USegmented<String>>(find.byKey(const ValueKey('export-kind'))).selected, 'attendance');
    expect(tester.widget<USegmented<String>>(find.byKey(const ValueKey('export-format'))).selected, 'xlsx');
  });

  for (final from in ['/courses/c1/attendance', '/courses/c1/attendance/summary']) {
    testWidgets('$from leads to the table', (tester) async {
      final api = await signedInApi({
        ...attendanceRoutes(),
        'GET /courses/c1/attendance/summary': (o) async => json({
          'closed_sessions': 1,
          'results': [summaryRow('u1', 1, onTime: 1)],
        }),
        _get: (o) async => json(matrixJson(const [], const {})),
      });
      app = await bootApp(tester, api, location: from, size: const Size(360, 780));
      await connectLive(tester, api);
      final entry = find.byKey(const ValueKey('attendance-table-open'));
      await tester.ensureVisible(entry);
      await tester.tap(entry);
      await tester.pumpAndSettle();
      expect(topPath(app), _page);
    });
  }
}
