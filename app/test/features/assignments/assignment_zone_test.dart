import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/time/course_zone.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';
import 'assignments_test.dart' show hwJson;

Future<FakeApi> _usStaffApi(Routes routes, {List<Map<String, Object?>>? list}) => signedInApi({
  ...courseRoutes(detail: {...courseDetail(), 'region': 'us'}),
  'GET /courses/c1/assignments': (o) async => json({
    'results': list ?? [hwJson('h1')],
    'next_cursor': null,
  }),
  ...routes,
});

void main() {
  final beforeOffset = deviceUtcOffset;
  setUp(() => deviceUtcOffset = (_) => const Duration(hours: 8));
  tearDown(() => deviceUtcOffset = beforeOffset);

  testWidgets('detail page shows the device time, with the time in New York beside it', (tester) async {
    // 2030-01-15 15:30 America/New_York (EST, UTC-5) = 2030-01-16 04:30 device (+8).
    final due = DateTime.utc(2030, 1, 15, 20, 30).millisecondsSinceEpoch;
    final api = await _usStaffApi(
      {
        'GET /assignments/h1/submissions': (o) async => json({'results': <Object>[], 'next_cursor': null}),
      },
      list: [hwJson('h1', due: due)],
    );
    await bootApp(tester, api, location: '/courses/c1/assignments/h1');
    expect(tester.widget<Text>(find.byKey(const ValueKey('hw-due'))).data, '截止 2030-01-16 04:30 · 課程時間 01-15 15:30（紐約）');
  });

  testWidgets('editor saves an untouched stored due date unchanged', (tester) async {
    final due = DateTime.utc(2030, 1, 15, 20, 30).millisecondsSinceEpoch;
    Map<String, dynamic>? patched;
    final api = await _usStaffApi(
      {
        'PATCH /assignments/h1': (o) async {
          patched = bodyOf(o);
          return json(hwJson('h1', due: due));
        },
      },
      list: [hwJson('h1', due: due, rev: 3)],
    );
    await bootApp(tester, api, location: '/courses/c1/assignments/h1/edit');
    // The course's time is under the field, not in it.
    expect(find.text('2030-01-16 04:30'), findsOneWidget);
    expect(find.text('課程時間 01-15 15:30（紐約）'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('hw-save')));
    await tester.pumpAndSettle();
    expect(patched, containsPair('due_at', due));
  });

  testWidgets('editor saves default and picked due dates as 23:59 of the device', (tester) async {
    final us = CourseZone.of('us');
    final created = <Map<String, dynamic>>[];
    final api = await _usStaffApi({
      'POST /courses/c1/assignments': (o) async {
        created.add(bodyOf(o));
        return json(hwJson('h2', title: 'HW'), 201);
      },
    });

    // Default due date: 7 days from now at 23:59 of the device.
    final beforeMs = DateTime.now().millisecondsSinceEpoch;
    await bootApp(tester, api, location: '/courses/c1/assignments/new');
    await tester.enterText(find.byKey(const ValueKey('hw-title')), 'Default due');
    await tester.tap(find.byKey(const ValueKey('hw-save-publish')));
    await tester.pumpAndSettle();
    final defaultDue = created.single['due_at'] as int;
    expect(us.clock(defaultDue), '23:59');
    expect(us.daysBetween(beforeMs, defaultDue), 7);

    // Picked due date: 2030-07-15 23:59 on the device (+8) = 15:59 UTC = 11:59 New York (EDT).
    await bootApp(tester, api, location: '/courses/c1/assignments/new');
    await tester.enterText(find.byKey(const ValueKey('hw-title')), 'Picked due');
    tester.widget<UDateTimeField>(find.byType(UDateTimeField)).onChanged!(DateTime(2030, 7, 15, 23, 59));
    await tester.pumpAndSettle();
    expect(find.text('2030-07-15 23:59'), findsOneWidget);
    expect(find.text('課程時間 11:59（紐約）'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('hw-save-publish')));
    await tester.pumpAndSettle();
    expect(created.last['due_at'], DateTime.utc(2030, 7, 15, 15, 59).millisecondsSinceEpoch);
  });
}
