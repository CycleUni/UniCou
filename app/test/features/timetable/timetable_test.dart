import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/time/clock.dart';
import 'package:unicou_app/features/courses/course_models.dart';
import 'package:unicou_app/features/timetable/timetable_page.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

/// Monday 2026-11-23 10:30 in Asia/Taipei.
final mondayMorning = DateTime.utc(2026, 11, 23, 2, 30);

Map<String, dynamic> meeting(String id, int weekday, String start, String end, [String? location]) => {
  'id': id,
  'weekday': weekday,
  'start_time': start,
  'end_time': end,
  'location': location,
};

Map<String, dynamic> withMeetings(Map<String, dynamic> course, List<Map<String, dynamic>> meetings) => {...course, 'meetings': meetings};

final calculus = withMeetings(courseSummary('c1', '微積分'), [
  meeting('m1', 1, '10:10', '12:00', 'R101'),
  meeting('m2', 3, '13:20', '15:10', 'R101'),
]);
final algebra = withMeetings(courseSummary('c2', '線性代數', role: 'student'), [meeting('m3', 1, '08:10', '10:00')]);

Future<ProviderContainer> openTimetable(
  WidgetTester tester,
  List<Map<String, dynamic>> courses, {
  Size size = const Size(390, 844),
  Map<String, dynamic>? me,
}) async {
  final api = await signedInApi(courseRoutes(list: courses), me: me);
  return bootApp(tester, api, location: '/timetable', size: size, extra: [clockProvider.overrideWithValue(() => mondayMorning)]);
}

void main() {
  test('entries are sorted by day and start; the weekend appears only when something meets then', () {
    final courses = [CourseSummary.fromJson(calculus), CourseSummary.fromJson(algebra)];
    final entries = timetableEntries(courses);
    expect([for (final e in entries) e.meeting.id], ['m3', 'm1', 'm2']);
    expect(timetableDays(entries), [1, 2, 3, 4, 5]);
    final weekend = timetableEntries([
      CourseSummary.fromJson(withMeetings(courseSummary('c3', '週末班'), [meeting('m9', 0, '09:00', '12:00')])),
    ]);
    expect(timetableDays(weekend), [1, 2, 3, 4, 5, 6, 0]);
  });

  testWidgets('compact: opens on the whole week; a block shows its details, then opens the course', (tester) async {
    final c = await openTimetable(tester, [calculus, algebra]);
    expect(find.byKey(const ValueKey('timetable-week')), findsOneWidget);
    for (final d in [1, 2, 3, 4, 5]) {
      expect(find.byKey(ValueKey('timetable-head-$d')), findsOneWidget);
    }
    expect(find.byKey(const ValueKey('timetable-block-c1-m1')), findsOneWidget);
    expect(find.byKey(const ValueKey('timetable-block-c2-m3')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('timetable-block-c1-m1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('timetable-details-c1-m1')), findsOneWidget);
    expect(find.text('週一 10:10–12:00'), findsOneWidget);
    expect(find.text('R101'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('timetable-open-course')));
    await pumpFrames(tester);
    expect(currentPath(c), '/courses/c1/live');
  });

  testWidgets('compact day view: today is picked; its meetings in time order; other days by chip; tap opens the course', (tester) async {
    final c = await openTimetable(tester, [calculus, algebra]);
    expect(currentPath(c), '/timetable');
    await tester.tap(find.byKey(const ValueKey('timetable-toggle-view')));
    await tester.pumpAndSettle();
    expect(tester.widget<ChoiceChip>(find.byKey(const ValueKey('timetable-day-1'))).selected, isTrue);
    expect(find.text('週一'), findsOneWidget);
    final first = tester.getTopLeft(find.byKey(const ValueKey('timetable-item-c2-m3'))).dy;
    final second = tester.getTopLeft(find.byKey(const ValueKey('timetable-item-c1-m1'))).dy;
    expect(first, lessThan(second));
    expect(find.text('10:10–12:00 · R101'), findsOneWidget);
    // 10:30: the calculus class is in progress.
    expect(find.descendant(of: find.byKey(const ValueKey('timetable-item-c1-m1')), matching: find.text('上課中')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('timetable-day-2')));
    await tester.pumpAndSettle();
    expect(find.text('這天沒有課'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('timetable-day-3')));
    await tester.pumpAndSettle();
    expect(find.text('13:20–15:10 · R101'), findsOneWidget);
    await tester.tap(find.text('微積分'));
    await pumpFrames(tester);
    expect(currentPath(c), '/courses/c1/live');
  });

  testWidgets('expanded: Mon–Fri grid, blocks with title / time / location, a now line on today, one colour per course', (tester) async {
    final c = await openTimetable(tester, [calculus, algebra], size: const Size(1280, 900));
    expect(find.byKey(const ValueKey('timetable-week')), findsOneWidget);
    for (final d in [1, 2, 3, 4, 5]) {
      expect(find.byKey(ValueKey('timetable-head-$d')), findsOneWidget);
    }
    expect(find.byKey(const ValueKey('timetable-head-6')), findsNothing);
    expect(find.byKey(const ValueKey('timetable-head-0')), findsNothing);
    final block = find.byKey(const ValueKey('timetable-block-c1-m1'));
    expect(find.descendant(of: block, matching: find.text('微積分')), findsOneWidget);
    expect(find.descendant(of: block, matching: find.text('10:10–12:00')), findsOneWidget);
    expect(find.descendant(of: block, matching: find.text('R101')), findsOneWidget);
    expect(find.byKey(const ValueKey('timetable-now')), findsOneWidget);
    // Same course, same colour; another course, another colour.
    Color colour(String key) => tester.widget<Material>(find.byKey(ValueKey(key))).color!;
    expect(colour('timetable-block-c1-m1'), colour('timetable-block-c1-m2'));
    expect(colour('timetable-block-c1-m1'), isNot(colour('timetable-block-c2-m3')));
    // The 10:10 block sits below the 08:10 one, on the same day column.
    expect(tester.getTopLeft(block).dy, greaterThan(tester.getTopLeft(find.byKey(const ValueKey('timetable-block-c2-m3'))).dy));

    await tester.tap(block);
    await pumpFrames(tester);
    expect(currentPath(c), '/courses/c1/live');
  });

  testWidgets('expanded: weekend columns when something meets then; overlapping courses share the slot', (tester) async {
    final weekend = withMeetings(courseSummary('c3', '週末班'), [meeting('m9', 6, '10:00', '12:00')]);
    final clash = withMeetings(courseSummary('c4', '通識'), [meeting('m8', 1, '11:00', '12:00')]);
    await openTimetable(tester, [calculus, weekend, clash], size: const Size(1280, 900));
    expect(find.byKey(const ValueKey('timetable-head-6')), findsOneWidget);
    expect(find.byKey(const ValueKey('timetable-head-0')), findsOneWidget);
    final a = tester.getRect(find.byKey(const ValueKey('timetable-block-c1-m1')));
    final b = tester.getRect(find.byKey(const ValueKey('timetable-block-c4-m8')));
    expect(a.overlaps(b), isFalse);
    expect(a.width, closeTo(b.width, 0.5));
  });

  testWidgets('no meeting times: staff are pointed to course settings, students told there are none', (tester) async {
    await openTimetable(tester, [courseSummary('c1', '微積分')]);
    expect(find.text('還沒有上課時間。到課程的「設定」新增上課時間後，就會顯示在這裡。'), findsOneWidget);
  });

  testWidgets('no meeting times (student)', (tester) async {
    await openTimetable(tester, [courseSummary('c1', '微積分', role: 'student')], me: meJson(role: 'student'));
    expect(find.text('你的課程還沒有設定上課時間'), findsOneWidget);
  });
}
