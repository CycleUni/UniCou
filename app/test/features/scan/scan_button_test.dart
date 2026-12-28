import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/features/attendance/scan_camera.dart';
import 'package:unicou_app/features/friends/profile_page.dart';
import 'package:unicou_app/features/friends/site_base.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

class _Camera implements ScanCamera {
  _Camera(this.problem);
  final CameraProblem? problem;
  final frames = StreamController<String>.broadcast();
  bool released = false;

  @override
  Stream<String> get codes => frames.stream;
  @override
  Widget preview() => const SizedBox.expand();
  @override
  Future<CameraProblem?> start() async => problem;
  @override
  Future<void> dispose() async {
    released = true;
    await frames.close();
  }
}

final _button = find.byKey(const ValueKey('home-scan'));
final _page = find.byKey(const ValueKey('scan-page'));

void main() {
  final cameras = <_Camera>[];
  CameraProblem? problem;
  setUp(() {
    cameras.clear();
    problem = null;
  });

  Future<FakeApi> open(WidgetTester tester, {bool camera = true}) async {
    final api = await signedInApi({...courseRoutes(), 'GET /me/home': (o) async => json(homeJson())});
    if (camera) {
      api.attendanceCamera = AttendanceCamera(
        available: true,
        autoStart: true,
        open: () {
          cameras.add(_Camera(problem));
          return cameras.last;
        },
      );
    }
    await bootApp(
      tester,
      api,
      location: '/home',
      size: const Size(390, 844),
      extra: [siteBaseProvider.overrideWithValue(Uri.parse('https://unicou.test/'))],
    );
    return api;
  }

  Future<void> show(WidgetTester tester, String raw) async {
    cameras.last.frames.add(raw);
    await tester.pumpAndSettle();
  }

  final site = Uri.parse('https://unicou.test/');

  testWidgets('between the bell and the account button; none without a camera', (tester) async {
    await open(tester);
    final x = tester.getCenter(_button).dx;
    expect(x, greaterThan(tester.getCenter(find.byKey(const ValueKey('home-notifications-button'))).dx));
    expect(x, lessThan(tester.getCenter(find.byKey(const ValueKey('account-button'))).dx));
    await tester.pumpWidget(const SizedBox());
    await open(tester, camera: false);
    expect(_button, findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an unknown QR is explained and the camera stays on; one of ours opens its page', (tester) async {
    await open(tester);
    await tester.tap(_button);
    await tester.pumpAndSettle();
    expect(_page, findsOneWidget);
    await show(tester, 'https://www.threads.net/@ya.ting');
    expect(find.text('無法使用此 QR code。僅支援 UniCou 的點名、加入課程、好友與分享題目集 QR code。'), findsOneWidget);
    expect(cameras.single.released, isFalse);
    await show(tester, site.resolve('courses/join?code=ABC234').toString());
    expect(_page, findsNothing);
    expect(cameras.single.released, isTrue);
    expect(
      tester
          .widget<EditableText>(find.descendant(of: find.byKey(const ValueKey('join-code')), matching: find.byType(EditableText)))
          .controller
          .text,
      'ABC234',
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets("a friend's QR shows whose it is before anything is sent", (tester) async {
    final api = await open(tester);
    await tester.tap(_button);
    await tester.pumpAndSettle();
    await show(tester, site.resolve('@ya.ting?pass=p1').toString());
    expect(tester.widget<ProfilePage>(find.byType(ProfilePage)).pass, 'p1');
    expect(api.calls('POST', '/friends/requests'), isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('no permission: the reason and a way to try again', (tester) async {
    problem = CameraProblem.denied;
    await open(tester);
    await tester.tap(_button);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('scan-problem')), findsOneWidget);
    expect(cameras.single.released, isTrue);
    problem = null;
    await tester.tap(find.byKey(const ValueKey('scan-retry')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('scan-problem')), findsNothing);
    expect(cameras, hasLength(2));
    await tester.pumpWidget(const SizedBox());
  });
}
