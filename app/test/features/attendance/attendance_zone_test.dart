import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/time/course_zone.dart';

import '../../helpers/attendance_fixtures.dart';
import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

/// A course in Japan, seen on a device in Taiwan (test/flutter_test_config.dart).
Future<FakeApi> _jpApi(Routes routes) => signedInApi({
  ...courseRoutes(detail: {...courseDetail(), 'region': 'jp'}),
  ...routes,
});

void main() {
  testWidgets('schedules: the pattern is on the course clock and says so; the next opening is on the device clock', (tester) async {
    final next = DateTime.utc(2026, 12, 1, 0, 10).millisecondsSinceEpoch;
    Map<String, dynamic>? body;
    final api = await _jpApi({
      'GET /courses/c1/attendance-schedules': (o) async => json({
        'results': [
          {...scheduleJson(nextOpenAt: next), 'timezone': 'Asia/Tokyo'},
        ],
      }),
      'POST /courses/c1/attendance-schedules': (o) async {
        body = bodyOf(o);
        return json({...scheduleJson(id: 'sc2'), 'timezone': 'Asia/Tokyo'}, 201);
      },
      'GET /courses/c1/attendance': (o) async => json({'results': <Object>[], 'next_cursor': null}),
    });
    await bootApp(tester, api, location: '/courses/c1/attendance/schedules', size: const Size(1200, 1600));
    expect(find.text('每週二 08:10（東京）'), findsOneWidget);
    expect(find.text('下次開放 2026-12-01 08:10 · 課程時間 09:10（東京）'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('new-schedule')));
    await tester.pumpAndSettle();
    expect(find.text('日期與時間以課程所在地（東京）為準；已過去的時間不會建立點名單。'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('create-schedule')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('create-schedule')));
    await tester.pumpAndSettle();
    expect(body, containsPair('timezone', CourseZone.of('jp').name));
    expect(body, containsPair('time_of_day', '08:10'));
  });
}
