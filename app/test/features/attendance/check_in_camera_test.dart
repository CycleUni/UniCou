import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart' show MobileScannerErrorCode, MobileScannerErrorDetails, MobileScannerException;
import 'package:unicou_app/core/l10n/locale.dart';
import 'package:unicou_app/features/attendance/check_in_page.dart';
import 'package:unicou_app/features/attendance/scan_camera.dart';
import 'package:unicou_app/features/attendance/scan_panel.dart';

import '../../helpers/attendance_fixtures.dart';
import '../../helpers/fake_api.dart';

class FakeCamera implements ScanCamera {
  FakeCamera(this.result);
  final Future<CameraProblem?> result;
  final frames = StreamController<String>.broadcast();
  bool started = false;
  bool released = false;

  @override
  Stream<String> get codes => frames.stream;
  @override
  Widget preview() => const SizedBox.expand(key: ValueKey('fake-preview'));
  @override
  Future<CameraProblem?> start() {
    started = true;
    return result;
  }

  @override
  Future<void> dispose() async {
    released = true;
    await frames.close();
  }
}

/// Every camera the page opened, in order.
class Cameras {
  Cameras({this.handheld = true, this.problem});
  final bool handheld;
  CameraProblem? problem;
  Future<CameraProblem?>? pendingStart;
  final opened = <FakeCamera>[];

  int get on => opened.where((c) => c.started && !c.released).length;

  AttendanceCamera get value => AttendanceCamera(
    available: true,
    autoStart: handheld,
    open: () {
      final c = FakeCamera(pendingStart ?? Future.value(problem));
      opened.add(c);
      return c;
    },
  );
}

final _panel = find.byType(ScanPanel);
final _scan = find.byKey(const ValueKey('att-scan'));
final _field = find.byKey(const ValueKey('attend-code'));

String qr({String sheet = 'a1', String code = '120034', int inMs = 15000}) =>
    'https://unicou.app/courses/c1/attendance/check-in?sheet=$sheet&code=$code&exp=${DateTime.now().millisecondsSinceEpoch + inMs}';

Map<String, Object?> _ok() => {
  'status': 'on_time',
  'checked_in_at': DateTime.utc(2026, 11, 21, 1, 3, 12).millisecondsSinceEpoch,
  'gps_flag': 'none',
};

bool _focused(WidgetTester tester) =>
    tester.widget<EditableText>(find.descendant(of: _field, matching: find.byType(EditableText))).focusNode.hasFocus;

Future<FakeApi> _open(
  WidgetTester tester,
  Cameras cameras, {
  Map<String, dynamic>? sheet,
  FakeResponse Function()? answer,
  Map<String, dynamic>? me,
  String location = '/courses/c1/attendance/check-in',
  Size size = const Size(390, 844),
  LanguagePref language = LanguagePref.zhTw,
}) async {
  final api = await signedInApi({
    ...attendanceRoutes(role: 'student'),
    'POST /attendance/a1/check-in': (o) async => answer?.call() ?? json(_ok()),
  }, me: me ?? meJson(id: 's1', role: 'student'));
  api
    ..language = language
    ..attendanceCamera = cameras.value;
  await bootApp(tester, api, location: location, settle: false, size: size);
  await connectLive(tester, api, attendance: [sheet ?? liveSheet(code: true)]);
  return api;
}

Future<void> _show(WidgetTester tester, Cameras cameras, String raw) async {
  cameras.opened.last.frames.add(raw);
  await pumpFrames(tester);
}

Future<void> _lifecycle(WidgetTester tester, List<AppLifecycleState> states) async {
  for (final s in states) {
    tester.binding.handleAppLifecycleStateChanged(s);
  }
  await pumpFrames(tester);
}

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.pump();
  await tester.tap(f);
  await pumpFrames(tester);
}

void main() {
  Future<void> close(WidgetTester tester, Cameras cameras) async {
    await tester.pumpWidget(const SizedBox());
    expect(cameras.on, 0, reason: 'the camera is let go when the page is');
  }

  List<Object?> sent(FakeApi api) => [for (final r in api.calls('POST', '/attendance/a1/check-in')) bodyOf(r)['code']];

  test('phones and tablets only: a laptop with a touch screen is a laptop', () {
    expect(
      [
        for (final p in TargetPlatform.values)
          if (isHandheld(p)) p,
      ],
      [TargetPlatform.android, TargetPlatform.iOS],
    );
  });

  test('what the scanner reports, in the three cases the page tells apart', () {
    MobileScannerException e(MobileScannerErrorCode code, [String? message]) => MobileScannerException(
      errorCode: code,
      errorDetails: MobileScannerErrorDetails(message: message),
    );
    expect(cameraProblemOf(e(MobileScannerErrorCode.permissionDenied)), CameraProblem.denied);
    expect(cameraProblemOf(e(MobileScannerErrorCode.unsupported)), CameraProblem.unavailable);
    expect(cameraProblemOf(e(MobileScannerErrorCode.genericError, 'NotReadableError: in use')), CameraProblem.busy);
    expect(cameraProblemOf(e(MobileScannerErrorCode.genericError)), CameraProblem.unavailable);
  });

  testWidgets('a phone scans at once: a code for this sheet checks in and lets go of the camera', (tester) async {
    final cameras = Cameras();
    final api = await _open(tester, cameras);
    expect(cameras.on, 1);
    expect(_field, findsOneWidget, reason: 'typing is on the same screen');
    expect(_focused(tester), isFalse, reason: 'no keyboard over the picture');
    final raw = qr();
    cameras.opened.single.frames
      ..add(raw)
      ..add(raw);
    await pumpFrames(tester);
    expect(sent(api), ['120034']);
    expect(cameras.on, 0);
    expect(find.byKey(const ValueKey('check-in-result')), findsOneWidget);
    expect(_scan, findsNothing);
    await close(tester, cameras);
  });

  testWidgets('typing works with the camera on', (tester) async {
    final cameras = Cameras();
    final api = await _open(tester, cameras);
    await tester.enterText(_field, '654321');
    await pumpFrames(tester);
    expect(sent(api), ['654321']);
    expect(cameras.on, 0);
    await close(tester, cameras);
  });

  testWidgets('a laptop shows the code entry, with the camera behind a button', (tester) async {
    final cameras = Cameras(handheld: false);
    final api = await _open(tester, cameras, size: const Size(1280, 900));
    expect(cameras.opened, isEmpty);
    expect(_focused(tester), isTrue);
    await _tap(tester, _scan);
    expect(cameras.on, 1);
    await _show(tester, cameras, qr());
    expect(sent(api), ['120034']);
    await close(tester, cameras);
  });

  testWidgets('no camera offered: no button', (tester) async {
    final api = await signedInApi(
      attendanceRoutes(role: 'student'),
      me: meJson(id: 's1', role: 'student'),
    );
    await bootApp(tester, api, location: '/courses/c1/attendance', settle: false);
    await connectLive(tester, api, attendance: [liveSheet(code: true)]);
    expect(_scan, findsNothing);
    expect(_panel, findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a wrong QR says why, sends nothing and the camera goes on', (tester) async {
    final cameras = Cameras();
    final api = await _open(tester, cameras);
    for (final (raw, text) in [
      (qr(sheet: 'old'), '此 QR code 不屬於本次點名，請掃描投影畫面目前顯示的 QR code'),
      ('https://example.com/hello', '此 QR code 不是 UniCou 的點名 QR code'),
      (qr(inMs: -1), 'QR code 中的點名碼已過期。請重新掃描，或輸入投影畫面目前顯示的點名碼。'),
    ]) {
      await _show(tester, cameras, raw);
      expect(find.text(text), findsOneWidget);
      expect(cameras.on, 1);
    }
    expect(sent(api), isEmpty);
    await _show(tester, cameras, qr());
    expect(sent(api), ['120034']);
    await close(tester, cameras);
  });

  testWidgets('a refused code: the button scans again, and the same QR is not sent twice', (tester) async {
    final cameras = Cameras();
    final api = await _open(tester, cameras, answer: () => FakeResponse.error(400, 'attendance.errCodeInvalid'));
    final raw = qr();
    await _show(tester, cameras, raw);
    expect(find.text('點名碼錯誤或已過期'), findsOneWidget);
    expect(cameras.on, 0);
    expect(_focused(tester), isFalse);
    await _tap(tester, _scan);
    expect(cameras.on, 1);
    await _show(tester, cameras, raw);
    expect(sent(api), ['120034']);
    await _show(tester, cameras, qr(code: '555555'));
    expect(sent(api), ['120034', '555555']);
    await close(tester, cameras);
  });

  for (final (problem, text) in [
    (CameraProblem.denied, '未取得相機權限'),
    (CameraProblem.busy, '其他 App 或分頁使用'),
    (CameraProblem.unavailable, '無法使用相機，請輸入點名碼'),
  ]) {
    testWidgets('$problem: typing, told why, never asked again by itself', (tester) async {
      final cameras = Cameras(problem: problem);
      final api = await _open(tester, cameras);
      expect(_panel, findsNothing);
      expect(find.textContaining(text), findsOneWidget);
      expect(_focused(tester), isTrue);
      expect(cameras.on, 0);
      // Another visit, and coming back to the app: still once.
      final router = GoRouter.of(tester.element(find.byType(CheckInPage)));
      router.go('/courses/c1/attendance/mine');
      await pumpFrames(tester);
      router.go('/courses/c1/attendance/check-in');
      await pumpFrames(tester);
      await _lifecycle(tester, [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]);
      expect(cameras.opened, hasLength(1));
      // Allowed in the settings meanwhile: the button.
      cameras.problem = null;
      await _tap(tester, _scan);
      expect(cameras.on, 1);
      await _show(tester, cameras, qr());
      expect(sent(api), ['120034']);
      await close(tester, cameras);
    });
  }

  testWidgets('let go in the background, on again with the app; a permission dialog does not close it', (tester) async {
    final cameras = Cameras();
    await _open(tester, cameras);
    await _lifecycle(tester, [AppLifecycleState.inactive]);
    expect(cameras.on, 1);
    await _lifecycle(tester, [AppLifecycleState.hidden]);
    expect(cameras.on, 0);
    await _lifecycle(tester, [AppLifecycleState.inactive, AppLifecycleState.resumed]);
    expect(cameras.on, 1);
    expect(cameras.opened, hasLength(2));
    await close(tester, cameras);
  });

  testWidgets('let go under another page, on again when back', (tester) async {
    final cameras = Cameras();
    await _open(tester, cameras);
    final nav = Navigator.of(tester.element(_panel), rootNavigator: true);
    unawaited(nav.push(MaterialPageRoute<void>(builder: (_) => const Scaffold())));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(cameras.on, 0);
    nav.pop();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(cameras.on, 1);
    await close(tester, cameras);
  });

  testWidgets('leaving while the permission question is open lets go too', (tester) async {
    final cameras = Cameras(handheld: false);
    await _open(tester, cameras);
    cameras.pendingStart = Completer<CameraProblem?>().future;
    await _tap(tester, _scan);
    expect(find.textContaining('正在開啟相機'), findsOneWidget);
    await _tap(tester, find.byKey(const ValueKey('att-camera-close')));
    expect(cameras.on, 0);
    expect(_focused(tester), isTrue);
    await close(tester, cameras);
  });

  group('the camera stays off', () {
    Future<void> off(WidgetTester tester, {Map<String, dynamic>? sheet, String? location, Map<String, dynamic>? me}) async {
      final cameras = Cameras();
      await _open(tester, cameras, sheet: sheet, me: me, location: location ?? '/courses/c1/attendance/check-in');
      expect(cameras.opened, isEmpty);
      await tester.pumpWidget(const SizedBox());
    }

    testWidgets('when no code is needed', (t) => off(t, sheet: liveSheet()));
    testWidgets('when already checked in', (t) => off(t, sheet: liveSheet(code: true, mine: _ok())));
    testWidgets('when the link brought a fresh code', (t) {
      final exp = DateTime.now().millisecondsSinceEpoch + 40000;
      return off(t, location: '/courses/c1/attendance/check-in?sheet=a1&code=120034&exp=$exp');
    });
    testWidgets(
      'during an exam session',
      (t) => off(
        t,
        me: {
          ...meJson(id: 's1', role: 'student'),
          'exam_session': {'activity_id': 'q1', 'course_id': 'c1', 'ends_at': DateTime.now().millisecondsSinceEpoch + 600000},
        },
      ),
    );
    testWidgets('once the sheet closes', (tester) async {
      final cameras = Cameras();
      final api = await _open(tester, cameras);
      expect(cameras.on, 1);
      api.live.last.push('attendance.closed', seq: 2, data: {'attendance_id': 'a1', 'closed_at': 1});
      await pumpFrames(tester);
      expect(cameras.on, 0);
      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets('a link whose code ran out opens the camera for the next one', (tester) async {
    final cameras = Cameras();
    final exp = DateTime.now().millisecondsSinceEpoch - 1000;
    await _open(tester, cameras, location: '/courses/c1/attendance/check-in?sheet=a1&code=120034&exp=$exp');
    expect(find.byKey(const ValueKey('qr-code-expired')), findsOneWidget);
    expect(cameras.on, 1);
    await close(tester, cameras);
  });

  for (final (name, size, scale, language, dark) in [
    ('320 px, text twice as large', const Size(320, 568), 2.0, LanguagePref.zhTw, false),
    ('320 px, English, dark', const Size(320, 568), 2.0, LanguagePref.en, true),
    ('a phone held sideways', const Size(667, 375), 1.0, LanguagePref.en, false),
    ('a tablet', const Size(820, 1180), 1.3, LanguagePref.zhTw, true),
  ]) {
    testWidgets('fits: $name', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      tester.platformDispatcher.platformBrightnessTestValue = dark ? Brightness.dark : Brightness.light;
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      final semantics = tester.ensureSemantics();
      final cameras = Cameras();
      await _open(tester, cameras, size: size, language: language);
      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.byKey(const ValueKey('fake-preview'))).height, lessThanOrEqualTo(size.height * 0.4));
      expect(find.bySemanticsLabel(language == LanguagePref.en ? 'Camera view' : '相機畫面'), findsOneWidget);
      await tester.ensureVisible(_field);
      await tester.pump();
      expect(_field.hitTestable(), findsOneWidget);
      cameras.problem = CameraProblem.denied;
      await _tap(tester, find.byKey(const ValueKey('att-camera-close')));
      await _tap(tester, _scan);
      expect(tester.takeException(), isNull);
      semantics.dispose();
      await close(tester, cameras);
    });
  }
}
