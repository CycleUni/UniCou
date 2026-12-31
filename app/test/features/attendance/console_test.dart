import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:unicou_app/core/platform/location.dart';
import 'package:unicou_app/core/routing/router.dart';
import 'package:unicou_app/shared/projector/projector_qr.dart';
import 'package:unicou_app/shared/projector/projector_shell.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/attendance_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../../shared/projector/projector_shell_test.dart' show projectorSizes;

Future<FakeApi> staffApi([Routes extra = const {}, List<Map<String, dynamic>> records = const []]) => signedInApi({
  ...attendanceRoutes(
    history: [sheetJson(id: 'old', records: 28)],
    records: records,
  ),
  ...extra,
});

/// The projected code is one digit per underlined cell: read them back in order.
String shownCode(WidgetTester tester) => tester
    .widgetList<Text>(find.descendant(of: find.byKey(const ValueKey('projected-code')), matching: find.byType(Text)))
    .map((t) => t.data)
    .join();

/// `GET /attendance/:id/code` with one slot that has [leftMs] to go.
Map<String, dynamic> codeBatchJson(String code, {int leftMs = 8000}) {
  final now = DateTime.now().millisecondsSinceEpoch;
  return {
    'server_now': now,
    'step_ms': 10000,
    'grace_ms': 5000,
    'codes': [
      {'code': code, 'starts_at': now + leftMs - 10000, 'ends_at': now + leftMs},
    ],
  };
}

void main() {
  testWidgets('no open sheet: history and summary entry; start quick → live panel with counts and roster', (tester) async {
    Map<String, dynamic>? created;
    final api = await staffApi(
      {
        'POST /courses/c1/attendance': (o) async {
          created = bodyOf(o);
          return json(sheetJson(status: 'open'), 201);
        },
      },
      [recordJson('u1'), recordJson('u2', seat: 2)],
    );
    await bootApp(tester, api, location: '/courses/c1/attendance', size: const Size(1280, 900));
    await connectLive(tester, api);
    expect(find.byKey(const ValueKey('sheet-old')), findsOneWidget);
    expect(find.text('28 筆'), findsOneWidget);
    expect(api.live.last.sent.map((m) => m['type']), containsAll(['hello', 'view']));

    await tester.tap(find.byKey(const ValueKey('start-attendance')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('create-attendance')));
    await tester.pumpAndSettle();
    expect(created, {'mode': 'quick', 'on_time_min': 3, 'late_min': 5, 'record_late': true, 'code_required': false, 'show_on_home': true});

    api.live.last.push('attendance.opened', seq: 2, data: liveSheet());
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('live-sheet')), findsOneWidget);
    expect(find.byKey(const ValueKey('countdown')), findsOneWidget);
    expect(find.text('學生u1'), findsOneWidget);

    api.live.last.push(
      'attendance.updated',
      seq: 3,
      data: {
        'attendance_id': 'a1',
        'counts': {'on_time': 1, 'late': 0, 'absent': 1, 'leave': 0, 'out_of_range': 0, 'roster': 2},
        'changed': {'user_id': 'u1', 'status': 'on_time', 'gps_flag': 'none'},
      },
    );
    await tester.pumpAndSettle();
    expect(find.text('準時 1'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('record-u1')), matching: find.text('準時')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a sheet is open: schedules, summary and past sheets can still be reached', (tester) async {
    Finder k(String key) => find.byKey(ValueKey(key));
    final api = await staffApi();
    final c = await bootApp(tester, api, location: '/courses/c1/attendance', size: const Size(390, 844), settle: false);
    await connectLive(tester, api, attendance: [liveSheet()]);
    expect(k('live-sheet'), findsOneWidget);
    expect(k('attendance-schedules'), findsOneWidget);
    expect(k('attendance-summary'), findsOneWidget);
    expect(k('start-attendance'), findsNothing);
    await tester.tap(k('attendance-view-history'));
    await tester.pumpAndSettle();
    expect(k('live-sheet'), findsNothing);
    expect(k('sheet-old'), findsOneWidget);
    expect(k('start-attendance'), findsNothing);
    await tester.tap(k('sheet-old'));
    await tester.pumpAndSettle();
    expect(topPath(c), '/courses/c1/attendance/old');
    c.read(routerProvider).pop();
    await tester.pumpAndSettle();
    await tester.tap(k('attendance-view-current'));
    await tester.pumpAndSettle();
    expect(k('live-sheet'), findsOneWidget);
    // The next sheet starts on what runs now, whatever was chosen for this one.
    await tester.tap(k('attendance-view-history'));
    api.live.last.push('attendance.settled', seq: 2, data: {'attendance_id': 'a1'});
    await tester.pumpAndSettle();
    expect(k('attendance-view-history'), findsNothing);
    api.live.last.push('attendance.opened', seq: 3, data: liveSheet(id: 'a2'));
    await tester.pumpAndSettle();
    expect(k('live-sheet'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('no past sheet while one is open: nothing there offers to start another', (tester) async {
    final api = await signedInApi(attendanceRoutes(history: const []));
    await bootApp(tester, api, location: '/courses/c1/attendance', size: const Size(390, 844), settle: false);
    await connectLive(tester, api, attendance: [liveSheet()]);
    await tester.tap(find.byKey(const ValueKey('attendance-view-history')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('attendance-empty')), findsOneWidget);
    expect(find.byKey(const ValueKey('attendance-empty-start')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('create: "show on student home" is on by default, can be unticked, and is not offered for manual sheets', (tester) async {
    Map<String, dynamic>? created;
    final api = await staffApi({
      'POST /courses/c1/attendance': (o) async {
        created = bodyOf(o);
        return json(sheetJson(status: 'open', showOnHome: false), 201);
      },
    });
    await bootApp(tester, api, location: '/courses/c1/attendance', size: const Size(1280, 900));
    await connectLive(tester, api);
    await tester.tap(find.byKey(const ValueKey('start-attendance')));
    await tester.pumpAndSettle();
    final sw = find.byKey(const ValueKey('show-on-home'));
    expect(tester.widget<USwitchRow>(sw).value, isTrue);
    expect(find.text('顯示在學生首頁'), findsOneWidget);
    expect(find.text('關閉後，學生需進入課程才能看到本次點名'), findsOneWidget);
    await tester.tap(find.text('人工點名'));
    await tester.pumpAndSettle();
    expect(sw, findsNothing);
    await tester.tap(find.descendant(of: find.byType(USegmented<String>), matching: find.text('快速點名')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(sw);
    await tester.tap(sw);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('create-attendance')));
    await tester.pumpAndSettle();
    expect(created!['show_on_home'], isFalse);
  });

  testWidgets('live panel: shows the sheet\'s "show on student home" and toggles it while open', (tester) async {
    final patches = <Map<String, dynamic>>[];
    var fail = false;
    final api = await staffApi(
      {
        'PATCH /attendance/a1': (o) async {
          patches.add(bodyOf(o));
          if (fail) return FakeResponse.error(500, 'common.errInternal');
          return json(sheetJson(status: 'open', showOnHome: bodyOf(o)['show_on_home'] as bool));
        },
      },
      [recordJson('u1')],
    );
    await bootApp(tester, api, location: '/courses/c1/attendance', size: const Size(1280, 900));
    await connectLive(tester, api, attendance: [liveSheet()]);
    final sw = find.byKey(const ValueKey('show-on-home'));
    expect(api.calls('GET', '/attendance/a1'), hasLength(1));
    expect(tester.widget<USwitchRow>(sw).value, isTrue);
    await tester.tap(sw);
    await tester.pumpAndSettle();
    expect(patches.single, {'show_on_home': false});
    expect(tester.widget<USwitchRow>(sw).value, isFalse);
    // A failed save puts the switch back and explains.
    fail = true;
    await tester.tap(sw);
    await tester.pumpAndSettle();
    expect(patches, hasLength(2));
    expect(tester.widget<USwitchRow>(sw).value, isFalse);
    expect(find.textContaining('系統發生錯誤'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('GPS: the teacher position becomes the centre with the chosen radius', (tester) async {
    Map<String, dynamic>? created;
    final api = await staffApi({
      'POST /courses/c1/attendance': (o) async {
        created = bodyOf(o);
        return json(sheetJson(mode: 'gps', status: 'open'), 201);
      },
    });
    await bootApp(tester, api, location: '/courses/c1/attendance', size: const Size(1280, 900));
    await connectLive(tester, api);
    await tester.tap(find.byKey(const ValueKey('start-attendance')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('GPS 點名'));
    await tester.pumpAndSettle();
    expect(find.text('範圍半徑 100 公尺'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('create-attendance')));
    await tester.pumpAndSettle();
    expect(created!['mode'], 'gps');
    expect(created!['radius_m'], 100);
    expect(created!['center'], {'lat': 25.0173, 'lng': 121.5398, 'accuracy_m': 12.0});
  });

  testWidgets('GPS with location denied for good: guidance + settings, nothing created', (tester) async {
    final api = await staffApi();
    api.location.problem = LocationProblem.deniedForever;
    await bootApp(tester, api, location: '/courses/c1/attendance', size: const Size(1280, 900));
    await connectLive(tester, api);
    await tester.tap(find.byKey(const ValueKey('start-attendance')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('GPS 點名'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('create-attendance')));
    await tester.pumpAndSettle();
    expect(find.text('定位權限已被拒絕，請到設定中允許 UniCou 使用位置。'), findsOneWidget);
    await tester.tap(find.text('開啟設定'));
    await tester.pumpAndSettle();
    expect(api.location.settingsOpened, isTrue);
    expect(api.calls('POST', '/courses/c1/attendance'), isEmpty);
  });

  testWidgets('close asks first; closing shows settling; settled returns to the history', (tester) async {
    final api = await staffApi(
      {
        'POST /attendance/a1/close': (o) async => json({'status': 'closing', 'closed_at': 1}),
      },
      [recordJson('u1')],
    );
    await bootApp(tester, api, location: '/courses/c1/attendance', size: const Size(1280, 900));
    await connectLive(
      tester,
      api,
      attendance: [
        liveSheet(counts: {'on_time': 0, 'late': 0, 'absent': 1, 'leave': 0, 'out_of_range': 0, 'roster': 1}),
      ],
    );
    await tester.tap(find.byKey(const ValueKey('close-attendance')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await pumpFrames(tester);
    expect(api.calls('POST', '/attendance/a1/close'), hasLength(1));
    api.live.last.push('attendance.closed', seq: 2, data: {'attendance_id': 'a1', 'closed_at': 1, 'reason': 'manual'});
    await pumpFrames(tester);
    // Non-blocking stop: back on the history with the sheet's settling row above it.
    expect(find.byKey(const ValueKey('settling-sheet-a1')), findsOneWidget);
    expect(find.byKey(const ValueKey('live-sheet')), findsNothing);
    final listsBefore = api.calls('GET', '/courses/c1/attendance').length;
    api.live.last.push('attendance.settled', seq: 3, data: {'attendance_id': 'a1', 'record_count': 1});
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('start-attendance')), findsOneWidget);
    expect(api.calls('GET', '/courses/c1/attendance').length, greaterThan(listsBefore));
  });

  testWidgets('override: suspicious rows are orange; mark late and confirm a location', (tester) async {
    final patches = <Map<String, dynamic>>[];
    final api = await staffApi(
      {
        'PATCH /attendance/a1/records/u1': (o) async {
          patches.add(bodyOf(o));
          return json({'user_id': 'u1', 'status': 'late', 'gps_flag': 'none', 'rev': 1});
        },
        'PATCH /attendance/a1/records/u2': (o) async {
          patches.add(bodyOf(o));
          return json({'user_id': 'u2', 'status': 'on_time', 'gps_flag': 'confirmed', 'rev': 3});
        },
      },
      [recordJson('u1'), recordJson('u2', status: 'on_time', gps: 'out_of_range', rev: 2, seat: 2, distance: 340)],
    );
    await bootApp(tester, api, location: '/courses/c1/attendance', size: const Size(1280, 900));
    await connectLive(tester, api, attendance: [liveSheet(mode: 'gps')]);
    expect(find.textContaining('疑似場外 (340 m)'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('record-u1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('set-late')));
    await tester.pumpAndSettle();
    expect(patches.last, {'rev': 0, 'status': 'late'});
    expect(find.descendant(of: find.byKey(const ValueKey('record-u1')), matching: find.text('遲到')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('record-u2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-gps')));
    await tester.pumpAndSettle();
    expect(patches.last, {'rev': 2, 'gps_flag': 'confirmed'});
    expect(find.textContaining('位置已確認'), findsOneWidget);
  });

  testWidgets('while settling there is no record to override: the settling row stands in for the sheet', (tester) async {
    final api = await staffApi({}, [recordJson('u1')]);
    await bootApp(tester, api, location: '/courses/c1/attendance', size: const Size(1280, 900));
    await connectLive(tester, api, attendance: [liveSheet(phase: 'closing')], settle: false);
    // Non-blocking settlement: the console is back on the history, so no override can be
    // attempted (and refused with attendance.errSettling) until the sheet lands there settled.
    expect(find.byKey(const ValueKey('settling-sheet-a1')), findsOneWidget);
    expect(find.byKey(const ValueKey('record-u1')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('projector page shows the code and rolls to the next prefetched one without another request', (tester) async {
    // Counted from the request, so that a slow machine does not use up the first code's time before the page stands.
    final api = await staffApi({
      'GET /attendance/a1/code': (o) async {
        final now = DateTime.now().millisecondsSinceEpoch;
        return json({
          'server_now': now,
          'step_ms': 10000,
          'grace_ms': 5000,
          'codes': [
            {'code': '120034', 'starts_at': now - 8500, 'ends_at': now + 1500},
            {'code': '998877', 'starts_at': now + 1500, 'ends_at': now + 11500},
            {'code': '554433', 'starts_at': now + 11500, 'ends_at': now + 21500},
          ],
        });
      },
    });
    await bootApp(tester, api, location: '/courses/c1/attendance', size: const Size(1280, 900));
    await connectLive(tester, api, attendance: [liveSheet(code: true)]);
    await tester.tap(find.byKey(const ValueKey('show-code')));
    await tester.pumpAndSettle();
    expect(shownCode(tester), '120034');
    expect(api.live.last.sent.where((m) => m['type'] == 'view').last['data'], {'mode': 'projector'});
    // Real time passes the slot boundary; the page's own tick switches to the next code.
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 1800)));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(shownCode(tester), '998877');
    expect(api.calls('GET', '/attendance/a1/code'), hasLength(1));
    await tester.tap(find.byKey(const ValueKey('projector-close')));
    await tester.pumpAndSettle();
    expect(api.live.last.sent.where((m) => m['type'] == 'view').last['data'], {'mode': 'console'});
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('start dialog starts from the teacher\'s remembered times and switches', (tester) async {
    Map<String, dynamic>? created;
    final api = await signedInApi(
      {
        ...attendanceRoutes(history: const []),
        'POST /courses/c1/attendance': (o) async {
          created = bodyOf(o);
          return json(sheetJson(status: 'open'), 201);
        },
      },
      me: {
        ...meJson(),
        'attendance_defaults': {'on_time_min': 7, 'late_min': 9, 'record_late': false, 'code_required': true},
      },
    );
    await bootApp(tester, api, location: '/courses/c1/attendance', size: const Size(1280, 900));
    await connectLive(tester, api);
    await tester.tap(find.byKey(const ValueKey('attendance-empty-start')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('create-attendance')));
    await tester.pumpAndSettle();
    expect(created, {'mode': 'quick', 'on_time_min': 7, 'late_min': 9, 'record_late': false, 'code_required': true, 'show_on_home': true});
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('projector page closes by itself when the teacher stops the sheet early', (tester) async {
    final api = await staffApi({'GET /attendance/a1/code': (o) async => json(codeBatchJson('120034'))});
    await bootApp(tester, api, location: '/courses/c1/attendance', size: const Size(1280, 900));
    await connectLive(tester, api, attendance: [liveSheet(code: true)]);
    await tester.tap(find.byKey(const ValueKey('show-code')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('projected-code')), findsOneWidget);
    api.live.last.push('attendance.closed', seq: 2, data: {'attendance_id': 'a1', 'closed_at': 1});
    await pumpFrames(tester);
    expect(find.byKey(const ValueKey('projected-code')), findsNothing);
    // Back on the console, where the stopped sheet is now its settling row (non-blocking stop).
    expect(find.byKey(const ValueKey('settling-sheet-a1')), findsOneWidget);
    expect(api.live.last.sent.where((m) => m['type'] == 'view').last['data'], {'mode': 'console'});
    // No more code fetches after it closed.
    final fetches = api.calls('GET', '/attendance/a1/code').length;
    await tester.pump(const Duration(seconds: 20));
    expect(api.calls('GET', '/attendance/a1/code'), hasLength(fetches));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('projector page closes when the server says the sheet no longer takes codes', (tester) async {
    final api = await staffApi({'GET /attendance/a1/code': (o) async => FakeResponse.error(409, 'attendance.errCodeNotEnabled')});
    await bootApp(tester, api, location: '/courses/c1/attendance', size: const Size(1280, 900));
    await connectLive(tester, api, attendance: [liveSheet(code: true)]);
    await tester.tap(find.byKey(const ValueKey('show-code')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('projected-code')), findsNothing);
    expect(find.byKey(const ValueKey('live-sheet')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('projector page opened on its own (a reload) says the roll call ended when it closes', (tester) async {
    final api = await staffApi({'GET /attendance/a1/code': (o) async => json(codeBatchJson('120034'))});
    await bootApp(tester, api, location: '/courses/c1/attendance/a1/code', size: const Size(1280, 900));
    await connectLive(tester, api, attendance: [liveSheet(code: true)]);
    await tester.pumpAndSettle();
    api.live.last.push('attendance.closed', seq: 2, data: {'attendance_id': 'a1', 'closed_at': 1});
    await pumpFrames(tester);
    expect(find.byKey(const ValueKey('projected-code')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('projector page: a failed code fetch shows the badge instead of staying silent', (tester) async {
    final api = await staffApi({'GET /attendance/a1/code': (o) async => FakeResponse.error(500, 'server.error')});
    await bootApp(tester, api, location: '/courses/c1/attendance', size: const Size(1280, 900));
    await connectLive(tester, api, attendance: [liveSheet(code: true)]);
    await tester.tap(find.byKey(const ValueKey('show-code')));
    await tester.pumpAndSettle();
    expect(find.textContaining('更新失敗'), findsOneWidget);
    // The first fetch failed: the page used to be stuck here. The badge's button asks again.
    api.routes['GET /attendance/a1/code'] = (o) async => json(codeBatchJson('120034'));
    await tester.tap(find.byKey(const ValueKey('projector-retry')));
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/attendance/a1/code'), hasLength(2));
    expect(find.textContaining('更新失敗'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('three failed reconnects show the banner and fall back to polling', (tester) async {
    final api = await staffApi();
    await bootApp(tester, api, location: '/courses/c1/attendance', size: const Size(1280, 900));
    await connectLive(tester, api);
    api.live.last.serverClose(1006);
    for (var i = 0; i < 2; i++) {
      // The first retry waits out the drop spread (up to 5 s, random); pump past it so a fresh
      // connection exists before failing its handshake.
      await tester.pump(const Duration(seconds: 6));
      api.live.last.failHandshake();
    }
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
    expect(find.byKey(const ValueKey('live-banner')), findsOneWidget);
    expect(api.calls('GET', '/courses/c1/live'), isNotEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('projector page fits 16:9, 4:3 and portrait with a QR to the check-in screen carrying the current code', (tester) async {
    for (final e in projectorSizes.entries) {
      final api = await staffApi({'GET /attendance/a1/code': (o) async => json(codeBatchJson('120034'))});
      await bootApp(tester, api, location: '/courses/c1/attendance', size: e.value);
      await connectLive(tester, api, attendance: [liveSheet(code: true)]);
      await tester.tap(find.byKey(const ValueKey('show-code')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: e.key);
      expect(shownCode(tester), '120034', reason: e.key);
      final data = tester.widget<ProjectorQr>(find.byKey(const ValueKey('projector-qr'))).data;
      expect(data, contains('/courses/c1/attendance/check-in?sheet=a1&code=120034&exp='), reason: e.key);
      // Worth no longer than the digits: gone 5 s (the grace) after the code rotates.
      final exp = int.parse(Uri.parse(data).queryParameters['exp']!);
      expect(exp - DateTime.now().millisecondsSinceEpoch, lessThanOrEqualTo(51000), reason: e.key);
      expect(tester.widget<QrImageView>(find.byType(QrImageView)).backgroundColor, const Color(0xFFFFFFFF));
      expect(find.byKey(const ValueKey('projector-qr-caption')), findsOneWidget, reason: e.key);
      final box = tester.getRect(find.byKey(const ValueKey('projector-qr')));
      expect(box.left, greaterThanOrEqualTo(0), reason: e.key);
      expect(box.right, lessThanOrEqualTo(e.value.width), reason: e.key);
      expect(box.bottom, lessThanOrEqualTo(e.value.height), reason: e.key);
      expect(box.width, greaterThanOrEqualTo(96), reason: e.key);
      expect(
        find.descendant(of: find.byType(ProjectorShell), matching: find.byType(Scrollable)),
        findsNothing,
        reason: e.key,
      );
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('create: an emptied time is asked for, never replaced by the default unseen', (tester) async {
    final api = await staffApi({'POST /courses/c1/attendance': (o) async => json(sheetJson(status: 'open'), 201)}, []);
    await bootApp(tester, api, location: '/courses/c1/attendance', size: const Size(1280, 900));
    await connectLive(tester, api);
    await tester.tap(find.byKey(const ValueKey('start-attendance')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('on-time-min')), '');
    await tester.tap(find.byKey(const ValueKey('create-attendance')));
    await tester.pumpAndSettle();
    expect(find.text('請輸入分鐘數'), findsOneWidget);
    expect(api.calls('POST', '/courses/c1/attendance'), isEmpty);
    await tester.pumpWidget(const SizedBox());
  });
}
