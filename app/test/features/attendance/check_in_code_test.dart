import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/config/app_config.dart';
import 'package:unicou_app/features/attendance/check_in_page.dart';

import '../../helpers/attendance_fixtures.dart';
import '../../helpers/course_fixtures.dart' show homeJson;
import '../../helpers/fake_api.dart';
import '../home/home_fixtures.dart' show live;

Future<FakeApi> studentApi([Routes extra = const {}]) =>
    signedInApi({...attendanceRoutes(role: 'student'), ...extra}, me: meJson(id: 's1', role: 'student'));

Map<String, Object?> result(String status, [String gps = 'none']) => {
  'status': status,
  'checked_in_at': DateTime.utc(2026, 11, 21, 1, 3, 12).millisecondsSinceEpoch,
  'gps_flag': gps,
};

final codeField = find.byKey(const ValueKey('attend-code'));
final checkInButton = find.byKey(const ValueKey('check-in'));

Future<void> open(WidgetTester tester, FakeApi api, Map<String, dynamic> sheet, {AppConfig config = testConfig}) async {
  await bootApp(tester, api, location: '/courses/c1/attendance', settle: false, config: config);
  await connectLive(tester, api, attendance: [sheet]);
}

/// The focus node of the invisible field under the cells.
bool codeFocused(WidgetTester tester) =>
    tester.widget<EditableText>(find.descendant(of: codeField, matching: find.byType(EditableText))).focusNode.hasFocus;

String codeText(WidgetTester tester) =>
    tester.widget<EditableText>(find.descendant(of: codeField, matching: find.byType(EditableText))).controller.text;

void main() {
  group('code entry', () {
    testWidgets('focuses the field and brings up the number pad on arrival', (tester) async {
      final api = await studentApi();
      await open(tester, api, liveSheet(code: true));
      expect(codeFocused(tester), isTrue);
      expect(tester.testTextInput.isVisible, isTrue);
      expect((tester.testTextInput.setClientArgs?['inputType'] as Map?)?['name'], 'TextInputType.number');
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('no field (and no keyboard) when the sheet needs no code', (tester) async {
      final api = await studentApi();
      await open(tester, api, liveSheet());
      expect(codeField, findsNothing);
      expect(tester.testTextInput.isVisible, isFalse);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('the last digit sends the code once, without a tap; typing while sending is ignored', (tester) async {
      final api = await studentApi({
        'POST /attendance/a1/check-in': (o) async {
          await Future<void>.delayed(const Duration(milliseconds: 300));
          return json(result('on_time'));
        },
      });
      await open(tester, api, liveSheet(code: true));
      await tester.enterText(codeField, '12345');
      await tester.pump();
      expect(api.calls('POST', '/attendance/a1/check-in'), isEmpty);
      await tester.enterText(codeField, '123456');
      await tester.pump();
      // Busy: further edits do nothing and nothing is sent twice.
      await tester.enterText(codeField, '1234');
      await tester.pump();
      expect(codeText(tester), '123456');
      expect(find.text('送出中…'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      final calls = api.calls('POST', '/attendance/a1/check-in');
      expect(calls, hasLength(1));
      expect(bodyOf(calls.single), {'device_id': 'device-1', 'code': '123456'});
      expect(calls.single.headers['Idempotency-Key'], isA<String>());
      expect(find.byKey(const ValueKey('check-in-result')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('the code length comes from the config, not a fixed 6', (tester) async {
      final api = await studentApi({'POST /attendance/a1/check-in': (o) async => json(result('on_time'))});
      await open(
        tester,
        api,
        liveSheet(code: true),
        config: AppConfig.fromJson({
          'policy': {'ATT_CODE_DIGITS': 4},
        }),
      );
      expect(find.byKey(const ValueKey('code-cell-3')), findsOneWidget);
      expect(find.byKey(const ValueKey('code-cell-4')), findsNothing);
      await tester.enterText(codeField, '987654');
      await tester.pumpAndSettle();
      expect(bodyOf(api.calls('POST', '/attendance/a1/check-in').single)['code'], '9876');
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a wrong code empties the cells and keeps focus; the next code goes out with the same key', (tester) async {
      var n = 0;
      final api = await studentApi({
        'POST /attendance/a1/check-in': (o) async => ++n == 1 ? FakeResponse.error(400, 'attendance.errCodeInvalid') : json(result('late')),
      });
      await open(tester, api, liveSheet(code: true));
      await tester.enterText(codeField, '111111');
      await tester.pumpAndSettle();
      expect(find.text('點名碼錯誤或已過期'), findsOneWidget);
      expect(codeText(tester), isEmpty);
      expect(codeFocused(tester), isTrue);
      // Typing again clears the message.
      await tester.enterText(codeField, '2');
      await tester.pump();
      expect(find.text('點名碼錯誤或已過期'), findsNothing);
      await tester.enterText(codeField, '222222');
      await tester.pumpAndSettle();
      final calls = api.calls('POST', '/attendance/a1/check-in');
      expect(calls.map((r) => bodyOf(r)['code']), ['111111', '222222']);
      expect(calls.map((r) => r.headers['Idempotency-Key']).toSet(), hasLength(1));
      expect(find.text('09:03 遲到'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('any other failure keeps the digits; the button resends them with the same key', (tester) async {
      var n = 0;
      final api = await studentApi({
        'POST /attendance/a1/check-in': (o) async => ++n == 1 ? FakeResponse.error(429, 'common.errRateLimited') : json(result('on_time')),
      });
      await open(tester, api, liveSheet(code: true));
      await tester.enterText(codeField, '123456');
      await tester.pumpAndSettle();
      expect(codeText(tester), '123456');
      expect(find.byKey(const ValueKey('check-in-result')), findsNothing);
      await tester.tap(checkInButton);
      await tester.pumpAndSettle();
      final calls = api.calls('POST', '/attendance/a1/check-in');
      expect(calls.map((r) => bodyOf(r)['code']), ['123456', '123456']);
      expect(calls.map((r) => r.headers['Idempotency-Key']).toSet(), hasLength(1));
      expect(find.byKey(const ValueKey('check-in-result')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('screen readers find one labelled code field with its length', (tester) async {
      final handle = tester.ensureSemantics();
      final api = await studentApi();
      await open(tester, api, liveSheet(code: true));
      final node = tester.getSemantics(find.bySemanticsLabel('點名碼'));
      expect(node.hint, '輸入教師投影的 6 位數字');
      expect(node.flagsCollection.isTextField, isTrue);
      expect(find.bySemanticsLabel('點名碼'), findsOneWidget);
      handle.dispose();
      await tester.pumpWidget(const SizedBox());
    });

    for (final width in [320.0, 390.0]) {
      testWidgets('200% text at ${width.toInt()}px: no overflow, every digit whole inside its cell', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final api = await signedInApi({
          ...attendanceRoutes(role: 'student'),
          'POST /attendance/a1/check-in': (o) async {
            await Future<void>.delayed(const Duration(seconds: 1));
            return json(result('on_time'));
          },
        }, me: meJson(id: 's1', role: 'student'));
        await bootApp(tester, api, location: '/courses/c1/attendance', settle: false, size: Size(width, 700));
        await connectLive(tester, api, attendance: [liveSheet(code: true)]);
        await tester.enterText(codeField, '888888');
        await tester.pump();
        expect(tester.takeException(), isNull);
        for (var i = 0; i < 6; i++) {
          final cell = tester.getRect(find.byKey(ValueKey('code-cell-$i')));
          final digit = tester.getRect(find.descendant(of: find.byKey(ValueKey('code-cell-$i')), matching: find.text('8')));
          expect(cell.contains(digit.topLeft) && cell.contains(digit.bottomRight - const Offset(0.01, 0.01)), isTrue, reason: 'cell $i');
          expect(digit.height, greaterThan(26 * 1.2), reason: 'scaled up, not shrunk back to 1×');
        }
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
        await tester.pumpWidget(const SizedBox());
      });
    }
  });

  group('one tap from Home', () {
    Future<FakeApi> homeStudent(Map<String, dynamic> sheet, [Routes extra = const {}]) => signedInApi({
      ...attendanceRoutes(role: 'student'),
      'GET /me/home': (o) async => json(
        homeJson(
          live: [live('a1', kind: 'attendance', title: '第 4 週點名')],
        ),
      ),
      ...extra,
    }, me: meJson(id: 's1', role: 'student'));

    Future<void> tapCheckIn(WidgetTester tester, FakeApi api, Map<String, dynamic> sheet) async {
      await tester.tap(find.byKey(const ValueKey('home-live-action-a1')));
      await pumpFrames(tester);
      await connectLive(tester, api, attendance: [sheet]);
    }

    testWidgets('GPS: the tap checks in straight away, above Home; back returns to Home', (tester) async {
      final api = await homeStudent(liveSheet(mode: 'gps'), {'POST /attendance/a1/check-in': (o) async => json(result('on_time'))});
      await bootApp(tester, api);
      await tapCheckIn(tester, api, liveSheet(mode: 'gps'));
      expect(find.byType(CheckInRoutePage), findsOneWidget);
      final req = api.calls('POST', '/attendance/a1/check-in').single;
      expect(bodyOf(req), containsPair('lat', 25.0173));
      expect(req.headers['Idempotency-Key'], isA<String>());
      expect(find.byKey(const ValueKey('check-in-result')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('class-back')));
      await tester.pumpAndSettle();
      expect(find.byType(CheckInRoutePage), findsNothing);
      expect(find.byKey(const ValueKey('home-live')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('code: lands on the focused field, nothing sent until the code is typed', (tester) async {
      final api = await homeStudent(liveSheet(code: true), {'POST /attendance/a1/check-in': (o) async => json(result('on_time'))});
      await bootApp(tester, api);
      await tapCheckIn(tester, api, liveSheet(code: true));
      expect(api.calls('POST', '/attendance/a1/check-in'), isEmpty);
      expect(codeFocused(tester), isTrue);
      await tester.enterText(codeField, '135790');
      await tester.pumpAndSettle();
      expect(bodyOf(api.calls('POST', '/attendance/a1/check-in').single)['code'], '135790');
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('already checked in: shows the result, sends nothing', (tester) async {
      final api = await homeStudent(liveSheet());
      await bootApp(tester, api);
      await tapCheckIn(tester, api, liveSheet(mine: result('on_time')));
      expect(find.byKey(const ValueKey('check-in-result')), findsOneWidget);
      expect(api.calls('POST', '/attendance/a1/check-in'), isEmpty);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a different sheet is open now: no automatic check-in', (tester) async {
      final api = await homeStudent(liveSheet());
      await bootApp(tester, api);
      await tapCheckIn(tester, api, liveSheet(id: 'a2'));
      expect(api.calls('POST', '/attendance/a2/check-in'), isEmpty);
      expect(checkInButton, findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  });
}
