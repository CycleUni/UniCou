import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/features/attendance/gps_map_page.dart';

import '../../helpers/attendance_fixtures.dart';
import '../../helpers/fake_api.dart';

const _wide = Size(1280, 900);

Future<FakeApi> mapApi(Map<String, dynamic> locations, [Routes extra = const {}]) => signedInApi({
  ...attendanceRoutes(
    history: [sheetJson(id: 'a1', mode: 'gps')],
  ),
  'GET /attendance/a1/locations': (o) async => json(locations),
  ...extra,
});

void main() {
  group('geometry', () {
    test('metres from the centre: north is +y, east is +x', () {
      final m = metresFrom(25.0, 121.5, 25.0 + 100 / 110574, 121.5);
      expect(m.dy, closeTo(100, 0.5));
      expect(m.dx, closeTo(0, 0.01));
      final e = metresFrom(25.0, 121.5, 25.0, 121.5 + 0.001);
      expect(e.dx, closeTo(100.9, 0.5));
    });

    test('far pins sit on the edge; the circle never shrinks to a dot', () {
      final g = GpsPlotGeometry(const Size(400, 400), radiusM: 100, offsets: const [Offset(0, 5000)]);
      expect(g.extentM, 400); // capped at 4 × radius
      final far = g.toPixel(const Offset(0, 5000));
      expect(far.clamped, isTrue);
      expect(far.at.dx, closeTo(200, 0.01));
      expect(far.at.dy, closeTo(GpsPlotGeometry.pad, 0.01)); // top edge (north)
      final near = g.toPixel(const Offset(0, 0));
      expect(near.clamped, isFalse);
      expect(near.at, const Offset(200, 200));
    });
  });

  testWidgets('history → GPS sheet → map: suspicious first; confirm the location', (tester) async {
    Map<String, dynamic>? patch;
    final api = await mapApi(
      locationsJson([pinJson('u1', north: 20, seat: 1), pinJson('u2', north: 260, gps: 'out_of_range', rev: 3, seat: 2)]),
      {
        'PATCH /attendance/a1/records/u2': (o) async {
          patch = bodyOf(o);
          return json({'user_id': 'u2', 'status': 'on_time', 'gps_flag': 'confirmed', 'rev': 4});
        },
      },
    );
    await bootApp(tester, api, location: '/courses/c1/attendance', size: _wide);
    await connectLive(tester, api);
    await tester.tap(find.byKey(const ValueKey('sheet-a1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('gps-map')));
    await tester.pumpAndSettle();

    expect(find.text('GPS 地圖核對'), findsOneWidget);
    expect(find.text('半徑 100 公尺 · 2 筆定位'), findsOneWidget);
    expect(find.byKey(const ValueKey('gps-plot')), findsOneWidget);
    final u2 = tester.getTopLeft(find.byKey(const ValueKey('pin-u2'))).dy;
    final u1 = tester.getTopLeft(find.byKey(const ValueKey('pin-u1'))).dy;
    expect(u2, lessThan(u1));
    expect(find.text('距中心 260 公尺 · 精度 ±10 公尺 · 疑似場外'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('pin-u2')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('pin-sheet')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('confirm-gps')));
    await tester.pumpAndSettle();
    expect(patch, {'rev': 3, 'gps_flag': 'confirmed'});
    expect(find.text('距中心 260 公尺 · 精度 ±10 公尺 · 已確認'), findsOneWidget);
  });

  testWidgets('tapping a dot on the plot opens that student; mark absent', (tester) async {
    Map<String, dynamic>? patch;
    final api = await mapApi(locationsJson([pinJson('u1', rev: 7)]), {
      'PATCH /attendance/a1/records/u1': (o) async {
        patch = bodyOf(o);
        return json({'user_id': 'u1', 'status': 'absent', 'gps_flag': 'none', 'rev': 8});
      },
    });
    await bootApp(tester, api, location: '/courses/c1/attendance/a1/map', size: _wide);
    // The pin sits on the centre of the plot.
    await tester.tapAt(tester.getCenter(find.byKey(const ValueKey('gps-plot'))));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('pin-sheet')), findsOneWidget);
    expect(find.byKey(const ValueKey('confirm-gps')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('mark-absent')));
    await tester.pumpAndSettle();
    expect(patch, {'rev': 7, 'status': 'absent'});
    expect(find.descendant(of: find.byKey(const ValueKey('pin-u1')), matching: find.text('未到')), findsOneWidget);
  });

  testWidgets('a tap away from every dot does nothing', (tester) async {
    final api = await mapApi(locationsJson([pinJson('u1')]));
    await bootApp(tester, api, location: '/courses/c1/attendance/a1/map', size: _wide);
    final plot = tester.getRect(find.byKey(const ValueKey('gps-plot')));
    await tester.tapAt(plot.topLeft + const Offset(30, 30));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('pin-sheet')), findsNothing);
  });

  testWidgets('without a pointer: the plot says the list is the way in, and a focused row opens the pin on Enter', (tester) async {
    final handle = tester.ensureSemantics();
    final api = await mapApi(locationsJson([pinJson('u1', gps: 'low_accuracy')]));
    await bootApp(tester, api, location: '/courses/c1/attendance/a1/map', size: _wide);
    expect(tester.getSemantics(find.byKey(const ValueKey('gps-plot'))).hint, contains('清單'));
    // The row takes focus like any control, and Enter activates it.
    final inRow = find.descendant(of: find.byKey(const ValueKey('pin-u1')), matching: find.byType(GestureDetector)).first;
    Focus.of(tester.element(inRow)).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('pin-sheet')), findsOneWidget);
    handle.dispose();
  });

  testWidgets('a conflicting edit reloads the positions', (tester) async {
    final api = await mapApi(locationsJson([pinJson('u1', gps: 'low_accuracy')]), {
      'PATCH /attendance/a1/records/u1': (o) async => FakeResponse.error(409, 'common.errConflict'),
    });
    await bootApp(tester, api, location: '/courses/c1/attendance/a1/map', size: _wide);
    await tester.tap(find.byKey(const ValueKey('pin-u1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-gps')));
    await tester.pumpAndSettle();
    expect(find.text('資料已被其他人修改，請重新載入'), findsOneWidget);
    expect(api.calls('GET', '/attendance/a1/locations'), hasLength(2));
  });

  testWidgets('a mocked position is named and can be settled like an outside one', (tester) async {
    Map<String, dynamic>? patch;
    final api = await mapApi(
      locationsJson([
        pinJson('u1'),
        pinJson('u2', seat: 2, reasons: ['mock_location', 'shared_device']),
      ]),
      {
        'PATCH /attendance/a1/records/u2': (o) async {
          patch = bodyOf(o);
          return json({'user_id': 'u2', 'status': 'on_time', 'gps_flag': 'confirmed', 'rev': 2});
        },
      },
    );
    await bootApp(tester, api, location: '/courses/c1/attendance/a1/map', size: _wide);
    expect(find.text('距中心 0 公尺 · 精度 ±10 公尺 · 裝置回報定位由軟體設定 · 同一裝置有多人簽到'), findsOneWidget);
    // Inside the circle, but not as green as one with nothing to check.
    Color? dot(String uid) => tester
        .widget<CircleAvatar>(find.descendant(of: find.byKey(ValueKey('pin-$uid')), matching: find.byType(CircleAvatar)))
        .backgroundColor;
    final context = tester.element(find.byKey(const ValueKey('gps-map')));
    expect(dot('u1'), gpsFlagColor(context, 'none'));
    expect(dot('u2'), gpsFlagColor(context, 'out_of_range'));
    expect(find.text('疑似場外或其他異常'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('pin-u2')));
    await tester.pumpAndSettle();
    expect(find.text('標示為已確認'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('confirm-gps')));
    await tester.pumpAndSettle();
    expect(patch, {'rev': 1, 'gps_flag': 'confirmed'});
    expect(find.textContaining('定位由軟體設定'), findsNothing);
    expect(dot('u2'), gpsFlagColor(context, 'confirmed'));
  });

  testWidgets('no positions yet / purged', (tester) async {
    final api = await mapApi(locationsJson([]));
    await bootApp(tester, api, location: '/courses/c1/attendance/a1/map', size: _wide);
    expect(find.byKey(const ValueKey('gps-no-pins')), findsOneWidget);

    api.routes['GET /attendance/a1/locations'] = (o) async => json(locationsJson([], purged: true));
    await tester.tap(find.byKey(const ValueKey('gps-map-reload')));
    await tester.pumpAndSettle();
    expect(find.text('定位資料已超過保留期限，已清除'), findsOneWidget);
  });

  testWidgets('quick sheets have no map button', (tester) async {
    final api = await signedInApi(attendanceRoutes(history: [sheetJson(id: 'a1')]));
    await bootApp(tester, api, location: '/courses/c1/attendance', size: _wide);
    await connectLive(tester, api);
    await tester.tap(find.byKey(const ValueKey('sheet-a1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('gps-map')), findsNothing);
  });

  testWidgets('live GPS sheet: the console links to the map', (tester) async {
    final api = await mapApi(locationsJson([pinJson('u1')]));
    await bootApp(tester, api, location: '/courses/c1/attendance', size: _wide);
    await connectLive(tester, api, attendance: [liveSheet(mode: 'gps')]);
    await tester.tap(find.byKey(const ValueKey('live-gps-map')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('pin-u1')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
