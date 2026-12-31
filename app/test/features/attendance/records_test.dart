import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/attendance_fixtures.dart';
import '../../helpers/fake_api.dart';

Map<String, Object?> summaryRow(String uid, int seat, {int onTime = 0, int late = 0, int absent = 0, int leave = 0}) => {
  'user_id': uid,
  'display_name': '學生$uid',
  'student_no': 'B$uid',
  'seat_no': seat,
  'on_time': onTime,
  'late': late,
  'absent': absent,
  'leave': leave,
  'attendance_rate': rateOf(onTime + late, onTime + late + absent + leave),
};

void main() {
  testWidgets('the records fill their place: a wide window, beside the list, a phone', (tester) async {
    Future<Rect> record(String location, Size size, {bool open = false}) async {
      final api = await signedInApi({
        ...attendanceRoutes(
          history: [sheetJson(id: 'a1')],
          records: [recordJson('u1')],
        ),
      });
      await bootApp(tester, api, location: location, size: size);
      if (open) {
        await connectLive(tester, api);
        await tester.tap(find.byKey(const ValueKey('sheet-a1')));
        await tester.pumpAndSettle();
      }
      final row = tester.getRect(find.byKey(const ValueKey('record-u1')));
      await tester.pumpWidget(const SizedBox.shrink());
      return row;
    }

    final wide = await record('/courses/c1/attendance/a1', const Size(1920, 1080));
    expect((wide.left, wide.right), (16, 1920 - 16));
    expect((await record('/courses/c1/attendance/a1', const Size(390, 844))).width, 390 - 32);
    expect((await record('/courses/c1/attendance', const Size(1920, 1080), open: true)).width, greaterThan(900));
  });

  testWidgets('a sheet called by its time says it once; one with a name of its own still tells when', (tester) async {
    final at = DateTime.utc(2026, 12, 30, 7, 30).subtract(const Duration(hours: 8)).millisecondsSinceEpoch;
    final api = await signedInApi(
      attendanceRoutes(
        history: [
          {...sheetJson(id: 'a1'), 'title': '2026-12-30 07:30', 'opened_at': at},
          {...sheetJson(id: 'a2'), 'title': '期中考', 'opened_at': at},
        ],
        records: const [],
      ),
    );
    await bootApp(tester, api, location: '/courses/c1/attendance', size: const Size(1280, 900));
    Finder time(String id) => find.descendant(of: find.byKey(ValueKey('sheet-$id')), matching: find.textContaining('2026-12-30 07:30'));
    expect(time('a1'), findsOneWidget);
    expect(find.text('快速點名 · 已結束'), findsOneWidget);
    expect(find.text('2026-12-30 07:30 · 快速點名 · 已結束'), findsOneWidget);
    expect(time('a2'), findsOneWidget);
  });

  testWidgets('history → a closed sheet: records list; leave with a leave type', (tester) async {
    Map<String, dynamic>? patch;
    final api = await signedInApi({
      ...attendanceRoutes(
        history: [sheetJson(id: 'a1')],
        records: [recordJson('u1', status: 'absent', rev: 4)],
      ),
      'PATCH /attendance/a1/records/u1': (o) async {
        patch = bodyOf(o);
        return json({'user_id': 'u1', 'status': 'leave', 'leave_type': '病假', 'gps_flag': 'none', 'rev': 5});
      },
    });
    await bootApp(tester, api, location: '/courses/c1/attendance', size: const Size(1280, 900));
    await connectLive(tester, api);
    await tester.tap(find.byKey(const ValueKey('sheet-a1')));
    await tester.pumpAndSettle();
    expect(find.text('出缺席紀錄'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('record-u1')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('leave-type')), '病假');
    await tester.tap(find.byKey(const ValueKey('set-leave')));
    await tester.pumpAndSettle();
    expect(patch, {'rev': 4, 'status': 'leave', 'leave_type': '病假'});
    expect(find.textContaining('病假'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('record-u1')), matching: find.text('請假')), findsOneWidget);
  });

  testWidgets('wide: the history stays beside the records; deleting there returns to the prompt', (tester) async {
    final api = await signedInApi({
      ...attendanceRoutes(
        history: [sheetJson(id: 'a1')],
        records: [recordJson('u1')],
      ),
      'DELETE /attendance/a1': (o) async => const FakeResponse(204),
    });
    await bootApp(tester, api, location: '/courses/c1/attendance', size: const Size(1280, 900));
    await connectLive(tester, api);
    expect(find.text('請選擇一場點名以查看紀錄'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('sheet-a1')));
    await tester.pumpAndSettle();
    expect(find.text('請選擇一場點名以查看紀錄'), findsNothing);
    expect(find.byKey(const ValueKey('record-u1')), findsOneWidget);
    expect(find.byKey(const ValueKey('sheet-a1')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('delete-sheet')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    expect(api.calls('DELETE', '/attendance/a1'), hasLength(1));
    expect(find.byKey(const ValueKey('record-u1')), findsNothing);
    expect(find.text('請選擇一場點名以查看紀錄'), findsOneWidget);
  });

  testWidgets('a conflicting edit reloads the records', (tester) async {
    final api = await signedInApi({
      ...attendanceRoutes(records: [recordJson('u1')]),
      'PATCH /attendance/a1/records/u1': (o) async => FakeResponse.error(409, 'common.errConflict'),
    });
    await bootApp(tester, api, location: '/courses/c1/attendance/a1', size: const Size(1280, 900));
    final loads = api.calls('GET', '/attendance/a1/records').length;
    await tester.tap(find.byKey(const ValueKey('record-u1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('set-late')));
    await tester.pumpAndSettle();
    expect(find.text('資料已被其他人修改，請重新載入'), findsOneWidget);
    expect(api.calls('GET', '/attendance/a1/records').length, loads + 1);
  });

  testWidgets('records come in pages: every page is loaded', (tester) async {
    final api = await signedInApi({
      ...attendanceRoutes(),
      'GET /attendance/a1/records': (o) async => o.queryParameters['cursor'] == null
          ? json({
              'results': [recordJson('u1')],
              'next_cursor': 'p2',
              'phase': 'closed',
              'counts': null,
            })
          : json({
              'results': [recordJson('u2', seat: 2)],
              'next_cursor': null,
              'phase': 'closed',
              'counts': null,
            }),
    });
    await bootApp(tester, api, location: '/courses/c1/attendance/a1');
    expect(find.text('學生u1'), findsOneWidget);
    expect(find.text('學生u2'), findsOneWidget);
  });

  testWidgets('delete asks first, then removes the sheet', (tester) async {
    final api = await signedInApi({
      ...attendanceRoutes(records: [recordJson('u1')]),
      'DELETE /attendance/a1': (o) async => const FakeResponse(204),
    });
    await bootApp(tester, api, location: '/courses/c1/attendance/a1');
    await tester.tap(find.byKey(const ValueKey('delete-sheet')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    expect(api.calls('DELETE', '/attendance/a1'), hasLength(1));
  });

  testWidgets('summary: totals table, sortable; CSV export is saved', (tester) async {
    final csv = utf8.encode('﻿座號,姓名\n');
    final api = await signedInApi({
      ...attendanceRoutes(),
      'GET /courses/c1/attendance/summary': (o) async => json({
        'closed_sessions': 4,
        'results': [summaryRow('u1', 1, onTime: 4), summaryRow('u2', 2, onTime: 1, absent: 3)],
      }),
      'GET /courses/c1/attendance/export': (o) async => FakeResponse(200, null, const {}, csv),
    });
    await bootApp(tester, api, location: '/courses/c1/attendance', size: const Size(1280, 900));
    await connectLive(tester, api);
    await tester.tap(find.byKey(const ValueKey('attendance-summary')));
    await tester.pumpAndSettle();
    expect(find.text('共 4 次點名（只計已結束的點名單）'), findsOneWidget);
    expect(find.byKey(const ValueKey('summary-table')), findsOneWidget);

    // Sort by absences, descending: u2 first.
    await tester.tap(find.text('未到'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('未到'));
    await tester.pumpAndSettle();
    final first = tester.getTopLeft(find.text('Bu2 學生u2')).dy;
    final second = tester.getTopLeft(find.text('Bu1 學生u1')).dy;
    expect(first, lessThan(second));

    // By rate, ascending: 25% before 100%.
    expect(find.text('25.0%'), findsOneWidget);
    await tester.tap(find.text('出席率'));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('Bu2 學生u2')).dy, lessThan(tester.getTopLeft(find.text('Bu1 學生u1')).dy));
    expect(tester.getTopLeft(find.text('100.0%')).dy, greaterThan(tester.getTopLeft(find.text('25.0%')).dy));

    await tester.tap(find.byKey(const ValueKey('export-csv')));
    await tester.pumpAndSettle();
    expect(api.saved.single.name, 'attendance-c1.csv');
    expect(api.saved.single.bytes, csv);
    expect(api.saved.single.mime, 'text/csv');
    expect(find.text('已匯出'), findsOneWidget);
  });

  testWidgets('summary on a phone: a long name wraps, so the counts are on screen', (tester) async {
    final api = await signedInApi({
      ...attendanceRoutes(),
      'GET /courses/c1/attendance/summary': (o) async => json({
        'closed_sessions': 4,
        'results': [
          {...summaryRow('u1', 1, onTime: 4), 'display_name': 'Alexandria Montgomery-Featherstone'},
        ],
      }),
    });
    await bootApp(tester, api, location: '/courses/c1/attendance/summary');
    expect(find.byKey(const ValueKey('summary-table')), findsOneWidget);
    expect(tester.getRect(find.text('準時')).right, lessThan(390));
    expect(tester.getRect(find.text('遲到')).right, lessThan(390));
    // The totals do not say which day: the sheets do.
    await tester.tap(find.byKey(const ValueKey('attendance-records')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('attendance-summary')), findsOneWidget);
  });

  testWidgets('summary empty state before any sheet has closed', (tester) async {
    final api = await signedInApi({
      ...attendanceRoutes(),
      'GET /courses/c1/attendance/summary': (o) async => json({'closed_sessions': 0, 'results': <Object>[]}),
    });
    await bootApp(tester, api, location: '/courses/c1/attendance/summary');
    expect(find.byKey(const ValueKey('summary-empty')), findsOneWidget);
  });
}
