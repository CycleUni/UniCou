import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/attendance_fixtures.dart';
import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

const _wide = Size(1280, 900);
const _small = Size(360, 640);
const _console = '/courses/c1/attendance';

Finder k(String key) => find.byKey(ValueKey(key));

/// 2026-12-30 08:10 in Taipei.
final _due = DateTime.utc(2026, 12, 30, 0, 10).millisecondsSinceEpoch;

/// Sheet a1 of a schedule, which opens [inMinutes] from now, or at [_due].
Map<String, dynamic> scheduled({String status = 'scheduled', String mode = 'quick', int? inMinutes}) => {
  ...sheetJson(id: 'a1', mode: mode, status: status, records: 0),
  'title': '週三點名',
  'opened_at': null,
  'schedule_id': 'sc1',
  'scheduled_open_at': inMinutes == null ? _due : DateTime.now().millisecondsSinceEpoch + inMinutes * 60000,
};

void main() {
  /// The server's copy of a1; opening it answers with [sheet] open.
  Future<(FakeApi, Map<String, dynamic> Function())> serve(Map<String, dynamic> sheet, [Routes extra = const {}]) async {
    var now = sheet;
    final api = await signedInApi({
      ...attendanceRoutes(records: [recordJson('u1')]),
      'GET /courses/c1/attendance': (o) async => json({
        'results': [now],
        'next_cursor': null,
      }),
      'GET /attendance/a1': (o) async => json(now),
      'POST /attendance/a1/open': (o) async {
        final t = DateTime.now().millisecondsSinceEpoch;
        now = {...now, 'status': 'open', 'opened_at': t, 'on_time_until': t + 180000, 'closes_at': t + 480000};
        return json(now);
      },
      ...extra,
    });
    return (api, () => now);
  }

  testWidgets('phone: a scheduled sheet says when it opens, never that the roster is empty; starting it lands on the live panel', (
    tester,
  ) async {
    final (api, _) = await serve(scheduled(inMinutes: 10));
    // Tall, so that the row under the live panel is built.
    final c = await bootApp(tester, api, location: _console, size: const Size(360, 1400));
    await connectLive(tester, api);
    await tester.tap(k('sheet-a1'));
    await tester.pumpAndSettle();
    expect(topPath(c), '$_console/a1');
    expect(k('sheet-scheduled'), findsOneWidget);
    expect(k('records-empty'), findsNothing);
    expect(find.descendant(of: k('sheet-scheduled'), matching: find.textContaining('預定')), findsOneWidget);
    expect(find.textContaining('自動取消'), findsOneWidget);
    expect(api.calls('GET', '/attendance/a1/records'), isEmpty);
    await tester.tap(k('start-scheduled'));
    await tester.pumpAndSettle();
    expect(api.calls('POST', '/attendance/a1/open'), hasLength(1));
    expect(topPath(c), _console);
    expect(k('live-sheet'), findsOneWidget);
    expect(find.text('學生u1'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('wide: started in the right pane, the live panel takes its place and the pane is empty afterwards', (tester) async {
    final (api, _) = await serve(scheduled(inMinutes: 10));
    await bootApp(tester, api, location: _console, size: _wide);
    await connectLive(tester, api);
    await tester.tap(k('sheet-a1'));
    await tester.pumpAndSettle();
    expect(k('sheet-scheduled'), findsOneWidget);
    await tester.tap(k('start-scheduled'));
    await tester.pumpAndSettle();
    expect(k('live-sheet'), findsOneWidget);
    await tester.tap(k('attendance-view-history'));
    await tester.pumpAndSettle();
    expect(k('sheet-scheduled'), findsNothing);
    expect(find.descendant(of: k('sheet-a1'), matching: find.textContaining('進行中')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a double tap starts it once', (tester) async {
    final answer = Completer<FakeResponse>();
    final (api, _) = await serve(scheduled(inMinutes: 10), {'POST /attendance/a1/open': (o) => answer.future});
    await bootApp(tester, api, location: '$_console/a1', size: _small);
    await tester.tap(k('start-scheduled'));
    await tester.tap(k('start-scheduled'), warnIfMissed: false);
    await tester.pump();
    await tester.tap(k('start-scheduled'), warnIfMissed: false);
    await pumpFrames(tester);
    expect(api.calls('POST', '/attendance/a1/open'), hasLength(1));
    answer.complete(FakeResponse.error(409, 'attendance.errAnotherOpen'));
    await tester.pumpAndSettle();
    expect(find.text('已有進行中的點名。請先結束該點名，再開始新的點名。'), findsOneWidget);
    expect(tester.widget<UButton>(k('start-scheduled')).busy, isFalse);
  });

  testWidgets('more than 30 minutes early asks first; no leaves it as it is', (tester) async {
    final (api, _) = await serve(scheduled(inMinutes: 45));
    await bootApp(tester, api, location: '$_console/a1', size: _small);
    await tester.tap(k('start-scheduled'));
    await tester.pumpAndSettle();
    expect(find.textContaining('確定要提前開始嗎'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(api.calls('POST', '/attendance/a1/open'), isEmpty);
    await tester.tap(k('start-scheduled'));
    await tester.pumpAndSettle();
    await tester.tap(k('confirm-ok'));
    await tester.pumpAndSettle();
    expect(api.calls('POST', '/attendance/a1/open'), hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('cancelled meanwhile: the refusal is shown and the page says that it never opened', (tester) async {
    var status = 'scheduled';
    final (api, _) = await serve(scheduled(), {
      'GET /attendance/a1': (o) async => json(scheduled(status: status)),
      'POST /attendance/a1/open': (o) async {
        status = 'cancelled';
        return FakeResponse.error(409, 'attendance.errNotOpenable');
      },
    });
    await bootApp(tester, api, location: '$_console/a1', size: _small);
    await tester.tap(k('start-scheduled'));
    await tester.pumpAndSettle();
    if (k('confirm-ok').evaluate().isNotEmpty) await tester.tap(k('confirm-ok'));
    await tester.pumpAndSettle();
    expect(find.text('這張點名單無法開放'), findsOneWidget);
    expect(k('sheet-cancelled'), findsOneWidget);
    expect(find.text('原定 2026-12-30 08:10 開放'), findsOneWidget);
    expect(k('start-scheduled'), findsNothing);
    expect(api.calls('GET', '/attendance/a1/records'), isEmpty);
  });

  testWidgets('opened by the schedule while the page waits: the records take over', (tester) async {
    final (api, _) = await serve(scheduled(inMinutes: 1));
    await bootApp(tester, api, location: '$_console/a1', size: _small);
    await connectLive(tester, api);
    expect(k('sheet-scheduled'), findsOneWidget);
    api.routes['GET /attendance/a1'] = (o) async => json({...sheetJson(status: 'open'), 'title': '週三點名'});
    api.live.last.push('attendance.opened', seq: 2, data: liveSheet());
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(k('sheet-scheduled'), findsNothing);
    expect(k('record-u1'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an archived course offers no start', (tester) async {
    final (api, _) = await serve(scheduled(), {
      'GET /courses/c1': (o) async => json({...courseDetail(role: 'owner'), 'archived_at': 1}),
    });
    await bootApp(tester, api, location: '$_console/a1', size: _small);
    expect(k('sheet-scheduled'), findsOneWidget);
    expect(k('start-scheduled'), findsNothing);
    expect(k('delete-sheet'), findsOneWidget);
  });

  testWidgets('a GPS sheet says whose position it uses, and has no map before it opens', (tester) async {
    final (api, _) = await serve(scheduled(mode: 'gps'));
    await bootApp(tester, api, location: '$_console/a1?mode=gps', size: _small);
    expect(find.textContaining('建立排程時的位置'), findsOneWidget);
    expect(k('gps-map'), findsNothing);
  });

  testWidgets('the page names its sheet: title, time and mode', (tester) async {
    final (api, _) = await serve({...sheetJson(), 'title': '期中考', 'opened_at': _due});
    await bootApp(tester, api, location: '$_console/a1', size: _small);
    expect(find.descendant(of: k('sheet-head'), matching: find.text('期中考')), findsOneWidget);
    expect(find.descendant(of: k('sheet-head'), matching: find.text('2026-12-30 08:10 · 快速點名')), findsOneWidget);
  });

  testWidgets('a sheet that cannot be read says so and can be tried again', (tester) async {
    final (api, sheet) = await serve(sheetJson(), {'GET /attendance/a1': (o) async => FakeResponse.error(500, 'common.errInternal')});
    await bootApp(tester, api, location: '$_console/a1', size: _small);
    expect(k('record-u1'), findsNothing);
    api.routes['GET /attendance/a1'] = (o) async => json(sheet());
    await tester.tap(find.text('重試'));
    await tester.pumpAndSettle();
    expect(k('record-u1'), findsOneWidget);
  });

  group('filters', () {
    Future<FakeApi> open(WidgetTester tester, Size size, {Routes extra = const {}}) async {
      final (api, _) = await serve(sheetJson(), {
        'GET /attendance/a1/records': (o) async => json({
          'results': [
            recordJson('u1', status: 'on_time', rev: 1, reasons: ['shared_device']),
            recordJson('u2', seat: 2),
            recordJson('u3', status: 'late', rev: 1, seat: 3),
            recordJson('u4', status: 'leave', rev: 1, seat: 4),
            recordJson('u5', seat: 5, reasons: const []),
          ],
          'next_cursor': null,
          'phase': 'closed',
          'counts': null,
        }),
        ...extra,
      });
      await bootApp(tester, api, location: '$_console/a1', size: size);
      return api;
    }

    List<String> rows(WidgetTester tester) => [
      for (final u in ['u1', 'u2', 'u3', 'u4', 'u5'])
        if (k('record-$u').evaluate().isNotEmpty) u,
    ];
    String chip(WidgetTester tester, String name) => tester.widget<UChip>(k('records-filter-$name')).label;

    for (final size in [const Size(360, 900), _wide]) {
      testWidgets('chips count and narrow, search covers name and number (${size.width.toInt()})', (tester) async {
        await open(tester, size);
        expect(tester.takeException(), isNull);
        expect(
          [
            for (final f in ['all', 'absent', 'late', 'leave', 'review']) chip(tester, f),
          ],
          ['全部 5', '未到 2', '遲到 1', '請假 1', '待確認 1'],
        );
        expect(rows(tester), ['u1', 'u2', 'u3', 'u4', 'u5']);
        await tester.tap(k('records-filter-absent'));
        await tester.pumpAndSettle();
        expect(rows(tester), ['u2', 'u5']);
        await tester.enterText(k('records-search'), ' bU5 ');
        await tester.pumpAndSettle();
        expect(rows(tester), ['u5']);
        await tester.enterText(k('records-search'), '學生u1');
        await tester.pumpAndSettle();
        expect(rows(tester), isEmpty);
        expect(k('records-no-match'), findsOneWidget);
        expect(k('records-empty'), findsNothing);
        await tester.tap(k('records-clear-filters'));
        await tester.pumpAndSettle();
        expect(rows(tester), hasLength(5));
        await tester.tap(k('records-filter-review'));
        await tester.pumpAndSettle();
        expect(rows(tester), ['u1']);
        await tester.tap(k('records-filter-review'));
        await tester.pumpAndSettle();
        expect(rows(tester), hasLength(5));
      });
    }

    testWidgets('a shared device is named, explained and settled by the teacher', (tester) async {
      Map<String, dynamic>? patch;
      await open(
        tester,
        const Size(360, 640),
        extra: {
          'PATCH /attendance/a1/records/u1': (o) async {
            patch = bodyOf(o);
            return json({'user_id': 'u1', 'status': 'on_time', 'gps_flag': 'confirmed', 'rev': 2});
          },
        },
      );
      expect(find.textContaining('同一裝置有多人簽到'), findsOneWidget);
      await tester.tap(k('record-u1'));
      await tester.pumpAndSettle();
      expect(find.descendant(of: k('review-reasons'), matching: find.byType(RichText)), findsOneWidget);
      expect(find.text('以上是供核對的跡象，並非違規的證明。'), findsOneWidget);
      expect(find.text('確認位置'), findsNothing);
      await tester.ensureVisible(k('confirm-gps'));
      await tester.tap(k('confirm-gps'));
      await tester.pumpAndSettle();
      expect(patch, {'rev': 1, 'gps_flag': 'confirmed'});
      expect(find.textContaining('同一裝置有多人簽到'), findsNothing);
      expect(chip(tester, 'review'), '待確認 0');
      expect(find.descendant(of: k('record-u1'), matching: find.textContaining('已確認')), findsOneWidget);
    });
  });
}
