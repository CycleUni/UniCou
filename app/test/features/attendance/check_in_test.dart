import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/platform/location.dart';
import 'package:unicou_app/core/routing/router.dart';
import 'package:unicou_app/shared/paper/paper.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/attendance_fixtures.dart';
import '../../helpers/fake_api.dart';

Future<FakeApi> studentApi([Routes extra = const {}]) =>
    signedInApi({...attendanceRoutes(role: 'student'), ...extra}, me: meJson(id: 's1', role: 'student'));

Map<String, Object?> result(String status, [String gps = 'none']) => {
  'status': status,
  'checked_in_at': DateTime.utc(2026, 11, 21, 1, 3, 12).millisecondsSinceEpoch,
  'gps_flag': gps,
};

Future<void> open(WidgetTester tester, FakeApi api, Map<String, dynamic> sheet) async {
  await bootApp(tester, api, location: '/courses/c1/attendance', settle: false);
  await connectLive(tester, api, attendance: [sheet]);
}

String checkInLink(String code, int expiresInMs) =>
    '/courses/c1/attendance/check-in?sheet=a1&code=$code&exp=${DateTime.now().millisecondsSinceEpoch + expiresInMs}';

/// The check-in page as one scan of [link] opens it; the next scan is another `go` on the returned container.
Future<ProviderContainer> scan(WidgetTester tester, FakeApi api, String link) async {
  final c = await bootApp(tester, api, location: link, settle: false);
  await connectLive(tester, api, attendance: [liveSheet(code: true)]);
  return c;
}

Future<void> scanAgain(WidgetTester tester, ProviderContainer c, String link) async {
  c.read(routerProvider).go(link);
  await pumpFrames(tester);
}

void main() {
  testWidgets('nothing open: says so', (tester) async {
    final api = await studentApi();
    await bootApp(tester, api, location: '/courses/c1/attendance', settle: false);
    await connectLive(tester, api);
    expect(find.byKey(const ValueKey('no-open-attendance')), findsOneWidget);
  });

  testWidgets('quick: check in with an Idempotency-Key and the device id; shows on time and server time', (tester) async {
    final api = await studentApi({'POST /attendance/a1/check-in': (o) async => json(result('on_time'))});
    await open(tester, api, liveSheet());
    expect(find.byKey(const ValueKey('countdown')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('check-in')));
    await tester.pumpAndSettle();
    final req = api.calls('POST', '/attendance/a1/check-in').single;
    expect(req.headers['Idempotency-Key'], isA<String>());
    expect(bodyOf(req), {'device_id': 'device-1'});
    expect(find.byKey(const ValueKey('check-in-result')), findsOneWidget);
    expect(find.text('準時'), findsOneWidget);
    expect(find.text('簽到時間 09:03:12'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the class comes in as dots, my own among them; how many, never who', (tester) async {
    final api = await studentApi({'POST /attendance/a1/check-in': (o) async => json(result('on_time'))});
    await open(tester, api, liveSheet());
    ClassDots dots() => tester.widget<ClassDots>(find.byKey(const ValueKey('class-dots')));
    api.live.last.push('attendance.count', seq: 0, data: {'attendance_id': 'a1', 'present': 11, 'roster': 30});
    await tester.pumpAndSettle();
    expect(find.text('已簽到 11 / 30'), findsOneWidget);
    expect((dots().filled, dots().total, dots().me), (11, 30, MyDot.waiting));
    await tester.tap(find.byKey(const ValueKey('check-in')));
    await tester.pumpAndSettle();
    expect(dots().me, MyDot.counted);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('pressed: the button says it is being sent, never "send again", until the server answers', (tester) async {
    final answer = Completer<FakeResponse>();
    final api = await studentApi({'POST /attendance/a1/check-in': (o) => answer.future});
    await open(tester, api, liveSheet());
    await tester.tap(find.byKey(const ValueKey('check-in')));
    await pumpFrames(tester);
    Finder label(String text) => find.descendant(of: find.byKey(const ValueKey('check-in')), matching: find.text(text));
    expect(label('送出中…'), findsOneWidget);
    expect(label('立即重送'), findsNothing);
    answer.complete(json(result('on_time')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('check-in-result')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  group('the large countdown', () {
    int shown(WidgetTester tester) {
      final [m, s] = tester.widget<Text>(find.byKey(const ValueKey('countdown'))).data!.split(':').map(int.parse).toList();
      return m * 60 + s;
    }

    /// Opened [openedAgo] minutes ago: on time for [onTime] minutes, then late for [late].
    Future<void> openAt(WidgetTester tester, {required int openedAgo, int onTime = 3, int late = 5}) async {
      final openedAt = DateTime.now().millisecondsSinceEpoch - openedAgo * 60000;
      final api = await studentApi();
      await open(tester, api, {
        ...liveSheet(),
        'opened_at': openedAt,
        'on_time_until': openedAt + onTime * 60000,
        'closes_at': openedAt + (onTime + late) * 60000,
      });
    }

    testWidgets('runs to the end of on time first, and says so', (tester) async {
      await openAt(tester, openedAgo: 1);
      expect(shown(tester), inInclusiveRange(100, 120));
      expect(find.text('準時簽到剩餘時間'), findsOneWidget);
      expect(find.text('距離點名結束'), findsNothing);
      // The bar says where "late" begins.
      expect(find.byKey(const ValueKey('remaining-parts')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('past on time: runs to the end, and says that it is late', (tester) async {
      await openAt(tester, openedAgo: 4);
      expect(shown(tester), inInclusiveRange(220, 240));
      expect(find.text('遲到簽到剩餘時間'), findsOneWidget);
      expect(find.text('準時簽到剩餘時間'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('changes over by itself while the page is open', (tester) async {
      final now = DateTime.now().millisecondsSinceEpoch;
      final api = await studentApi();
      await open(tester, api, {...liveSheet(), 'opened_at': now - 60000, 'on_time_until': now + 1500, 'closes_at': now + 300000});
      expect(find.text('準時簽到剩餘時間'), findsOneWidget);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 1600)));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('遲到簽到剩餘時間'), findsOneWidget);
      expect(shown(tester), greaterThan(280));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('nobody is late on this sheet: one countdown to its end, no word of late', (tester) async {
      await openAt(tester, openedAgo: 1, onTime: 8, late: 0);
      expect(shown(tester), inInclusiveRange(400, 420));
      expect(find.text('距離點名結束'), findsOneWidget);
      expect(find.byKey(const ValueKey('remaining-parts')), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets('gps: sends the position; out of range says the teacher will check', (tester) async {
    final api = await studentApi({'POST /attendance/a1/check-in': (o) async => json(result('late', 'out_of_range'))});
    await open(tester, api, liveSheet(mode: 'gps'));
    await tester.tap(find.byKey(const ValueKey('check-in')));
    await tester.pumpAndSettle();
    expect(bodyOf(api.calls('POST', '/attendance/a1/check-in').single), {
      'lat': 25.0173,
      'lng': 121.5398,
      'accuracy_m': 12.0,
      'device_id': 'device-1',
    });
    expect(find.text('遲到'), findsOneWidget);
    expect(find.byKey(const ValueKey('gps-pending')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  for (final (problem, text) in [
    (LocationProblem.denied, '使用 GPS 點名需要定位權限。請允許權限後再試。'),
    (LocationProblem.serviceDisabled, '裝置的定位服務已關閉，請開啟後再試。'),
  ]) {
    testWidgets('gps with $problem: guidance, no request', (tester) async {
      final api = await studentApi();
      api.location.problem = problem;
      await open(tester, api, liveSheet(mode: 'gps'));
      await tester.tap(find.byKey(const ValueKey('check-in')));
      await tester.pumpAndSettle();
      expect(find.text(text), findsOneWidget);
      expect(api.calls('POST', '/attendance/a1/check-in'), isEmpty);
      // Fixed in settings → the retry reads the position again.
      api.location.problem = null;
      api.routes['POST /attendance/a1/check-in'] = (o) async => json(result('on_time'));
      await tester.tap(find.byKey(const ValueKey('check-in')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('check-in-result')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('code required: button waits for 6 digits; a wrong code is reported', (tester) async {
    final api = await studentApi({'POST /attendance/a1/check-in': (o) async => FakeResponse.error(400, 'attendance.errCodeInvalid')});
    await open(tester, api, liveSheet(code: true));
    final button = find.byKey(const ValueKey('check-in'));
    expect(tester.widget<UButton>(find.descendant(of: button, matching: find.byType(UButton))).onPressed, isNull);
    await tester.enterText(find.byKey(const ValueKey('attend-code')), '123456');
    await tester.pump();
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(bodyOf(api.calls('POST', '/attendance/a1/check-in').single)['code'], '123456');
    expect(find.text('點名碼錯誤或已過期'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('scanned QR with a fresh code: checks in without typing', (tester) async {
    final api = await studentApi({'POST /attendance/a1/check-in': (o) async => json(result('on_time'))});
    final exp = DateTime.now().millisecondsSinceEpoch + 40000;
    await bootApp(tester, api, location: '/courses/c1/attendance/check-in?sheet=a1&code=120034&exp=$exp', settle: false);
    await connectLive(tester, api, attendance: [liveSheet(code: true)]);
    expect(bodyOf(api.calls('POST', '/attendance/a1/check-in').single), {'code': '120034', 'device_id': 'device-1'});
    expect(find.byKey(const ValueKey('check-in-result')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('scanned QR with an expired code: nothing is sent, the student is told', (tester) async {
    final api = await studentApi();
    final exp = DateTime.now().millisecondsSinceEpoch - 1000;
    await bootApp(tester, api, location: '/courses/c1/attendance/check-in?sheet=a1&code=120034&exp=$exp', settle: false);
    await connectLive(tester, api, attendance: [liveSheet(code: true)]);
    expect(api.calls('POST', '/attendance/a1/check-in'), isEmpty);
    expect(find.byKey(const ValueKey('qr-code-expired')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a newer QR while the page is open: its code is sent', (tester) async {
    final api = await studentApi({'POST /attendance/a1/check-in': (o) async => json(result('on_time'))});
    final c = await scan(tester, api, checkInLink('120034', -1000));
    expect(api.calls('POST', '/attendance/a1/check-in'), isEmpty);
    expect(find.byKey(const ValueKey('qr-code-expired')), findsOneWidget);
    await scanAgain(tester, c, checkInLink('998877', 40000));
    expect(bodyOf(api.calls('POST', '/attendance/a1/check-in').single)['code'], '998877');
    expect(find.byKey(const ValueKey('check-in-result')), findsOneWidget);
    expect(find.byKey(const ValueKey('qr-code-expired')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a newer QR that is itself expired: nothing is sent', (tester) async {
    final api = await studentApi();
    final c = await scan(tester, api, checkInLink('120034', -2000));
    await scanAgain(tester, c, checkInLink('998877', -1000));
    expect(api.calls('POST', '/attendance/a1/check-in'), isEmpty);
    expect(find.byKey(const ValueKey('qr-code-expired')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a newer QR after a refused code: sent, and the old message goes; an expired one takes the old digits away', (tester) async {
    var n = 0;
    final api = await studentApi({
      'POST /attendance/a1/check-in': (o) async =>
          ++n == 1 ? FakeResponse.error(400, 'attendance.errCodeInvalid') : json(result('on_time')),
    });
    final c = await scan(tester, api, checkInLink('120034', 40000));
    expect(find.text('點名碼錯誤或已過期'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('attend-code')), '123');
    await scanAgain(tester, c, checkInLink('445566', -1000));
    expect(find.text('點名碼錯誤或已過期'), findsNothing);
    expect(tester.widget<EditableText>(find.byType(EditableText)).controller.text, isEmpty);
    expect(api.calls('POST', '/attendance/a1/check-in'), hasLength(1));
    await scanAgain(tester, c, checkInLink('998877', 40000));
    expect(bodyOf(api.calls('POST', '/attendance/a1/check-in').last)['code'], '998877');
    expect(find.byKey(const ValueKey('check-in-result')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a newer QR while the first is on its way: one request', (tester) async {
    final answer = Completer<FakeResponse>();
    final api = await studentApi({'POST /attendance/a1/check-in': (o) => answer.future});
    // The first link is too old, so the page has settled when the two that count arrive.
    final c = await scan(tester, api, checkInLink('111111', -1000));
    await scanAgain(tester, c, checkInLink('120034', 40000));
    await scanAgain(tester, c, checkInLink('998877', 40000));
    answer.complete(json(result('on_time')));
    await pumpFrames(tester);
    expect(bodyOf(api.calls('POST', '/attendance/a1/check-in').single)['code'], '120034');
    expect(find.byKey(const ValueKey('check-in-result')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a QR scanned again after checking in: nothing is sent twice', (tester) async {
    final api = await studentApi({'POST /attendance/a1/check-in': (o) async => json(result('on_time'))});
    final c = await scan(tester, api, checkInLink('120034', 40000));
    await scanAgain(tester, c, checkInLink('998877', 40000));
    expect(api.calls('POST', '/attendance/a1/check-in'), hasLength(1));
    expect(find.byKey(const ValueKey('check-in-result')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('503 twice then success: retried with the same Idempotency-Key', (tester) async {
    var n = 0;
    final api = await studentApi({
      'POST /attendance/a1/check-in': (o) async => ++n < 3 ? FakeResponse.error(503, 'common.errUnavailable') : json(result('on_time')),
    });
    await open(tester, api, liveSheet());
    await tester.tap(find.byKey(const ValueKey('check-in')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    final keys = api.calls('POST', '/attendance/a1/check-in').map((r) => r.headers['Idempotency-Key']).toSet();
    expect(n, 3);
    expect(keys, hasLength(1));
    expect(find.byKey(const ValueKey('check-in-result')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('already checked in (from the snapshot) shows the result straight away', (tester) async {
    final api = await studentApi();
    await open(tester, api, liveSheet(mine: result('on_time')));
    expect(find.byKey(const ValueKey('check-in-result')), findsOneWidget);
    expect(find.byKey(const ValueKey('check-in')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('offline: the notice shows and the button still presses (the check-in queues, D1)', (tester) async {
    final api = await studentApi();
    await open(tester, api, liveSheet());
    api.connectivity.add([ConnectivityResult.none]);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('offline')), findsOneWidget);
    expect(
      tester.widget<UButton>(find.descendant(of: find.byKey(const ValueKey('check-in')), matching: find.byType(UButton))).onPressed,
      isNotNull,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('closing sheet: no check-in button', (tester) async {
    final api = await studentApi();
    await open(tester, api, liveSheet(phase: 'closing'));
    expect(find.byKey(const ValueKey('attendance-closed')), findsOneWidget);
    expect(find.byKey(const ValueKey('check-in')), findsNothing);
  });

  testWidgets('students never see the staff console', (tester) async {
    final api = await studentApi();
    await open(tester, api, liveSheet());
    expect(find.byKey(const ValueKey('start-attendance')), findsNothing);
    expect(api.calls('GET', '/courses/c1/attendance'), isEmpty);
    await tester.pumpWidget(const SizedBox());
  });
}
