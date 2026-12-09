import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/time/clock.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

final mondayMorning = DateTime.utc(2026, 11, 23, 2, 30);

Map<String, dynamic> entryJson(String id, String title, int weekday, int from, int to) => {
  ...meetingJson(id, weekday, from, to),
  'title': title,
  'teacher': null,
};

void main() {
  testWidgets('a hand-added class shows in the week; adding one PUTs the whole list', (tester) async {
    Map<String, dynamic>? sent;
    var saved = [entryJson('p1', '社團活動', 2, 7, 8)];
    final api = await signedInApi({
      ...courseRoutes(),
      'GET /me/timetable': (o) async => json({'periods': periodTable(), 'entries': saved}),
      'PUT /me/timetable': (o) async {
        sent = bodyOf(o);
        saved = [...saved, entryJson('p2', '通識音樂', 3, 4, 5)];
        return json({'periods': periodTable(), 'entries': saved});
      },
    });
    await bootApp(
      tester,
      api,
      location: '/timetable',
      size: const Size(1280, 900),
      extra: [clockProvider.overrideWithValue(() => mondayMorning)],
    );
    // No courses at all, but the own class keeps the grid (not the empty state).
    expect(find.byKey(const ValueKey('timetable-empty')), findsNothing);
    expect(find.text('社團活動'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('timetable-add-personal')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('personal-title')), '通識音樂');
    await tester.pump();
    final save = tester.widget<UButton>(find.byKey(const ValueKey('personal-save')));
    expect(save.onPressed, isNotNull, reason: 'save enabled');
    await tester.tap(find.byKey(const ValueKey('personal-save')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('personal-entry-dialog')), findsNothing);
    final entries = (sent!['entries'] as List).cast<Map<String, dynamic>>();
    expect(entries, hasLength(2));
    expect(entries.first['title'], '社團活動');
    expect(entries.last['title'], '通識音樂');
    expect(find.text('通識音樂'), findsOneWidget);
  });

  testWidgets('tapping a hand-added class shows its details like a course, with edit; delete removes it', (tester) async {
    Map<String, dynamic>? sent;
    final api = await signedInApi({
      ...courseRoutes(),
      'GET /me/timetable': (o) async => json({
        'periods': periodTable(),
        'entries': [entryJson('p1', '社團活動', 1, 2, 3)],
      }),
      'PUT /me/timetable': (o) async {
        sent = bodyOf(o);
        return json({'periods': periodTable(), 'entries': <Object>[]});
      },
    });
    await bootApp(
      tester,
      api,
      location: '/timetable',
      size: const Size(1280, 900),
      extra: [clockProvider.overrideWithValue(() => mondayMorning)],
    );
    await tester.tap(find.text('社團活動'));
    await tester.pumpAndSettle();
    // Details first (name, time, room), the same sheet a course shows: edit instead of open course.
    expect(find.byKey(const ValueKey('personal-entry-dialog')), findsNothing);
    expect(find.byKey(const ValueKey('timetable-open-course')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('timetable-edit-entry')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('personal-entry-dialog')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('personal-delete')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    expect(sent, {'entries': <Object>[]});
  });
}
