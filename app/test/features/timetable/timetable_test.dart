import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/time/clock.dart';
import 'package:unicou_app/features/courses/course_models.dart';
import 'package:unicou_app/features/periods/period_models.dart';
import 'package:unicou_app/features/timetable/timetable_page.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

/// Monday 2026-11-23 10:30 in Asia/Taipei.
final mondayMorning = DateTime.utc(2026, 11, 23, 2, 30);

Map<String, dynamic> withMeetings(Map<String, dynamic> course, List<Map<String, dynamic>> meetings, {Map<String, dynamic>? periods}) => {
  ...course,
  'meetings': meetings,
  'periods': periods ?? periodTable(),
};

// Built-in periods: index 2–3 = 10:20–12:10, 5–6 = 13:20–15:10, 0–1 = 08:10–10:00.
final calculus = withMeetings(courseSummary('c1', '微積分'), [
  meetingJson('m1', 1, 2, 3, location: 'R101'),
  meetingJson('m2', 3, 5, 6, location: 'R101'),
]);
final algebra = withMeetings(courseSummary('c2', '線性代數', role: 'student'), [meetingJson('m3', 1, 0, 1)]);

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
      CourseSummary.fromJson(withMeetings(courseSummary('c3', '週末班'), [meetingJson('m9', 0, 1, 3)])),
    ]);
    expect(timetableDays(weekend), [1, 2, 3, 4, 5, 6, 0]);
    // Rows: the viewer's table, longer when a meeting reaches further.
    expect(timetableRowCount(PeriodTable.builtin, entries), 14);
    final short = PeriodTable.fromJson(periodTable(rows: builtinPeriodRows.take(3).toList(), source: 'user'));
    expect(timetableRowCount(short, entries), 7);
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
    expect(find.text('週一 第3–4節（10:20–12:10）'), findsOneWidget);
    expect(find.text('R101'), findsOneWidget);
    // Same table as the viewer: no note about the course's own times.
    expect(find.byKey(const ValueKey('timetable-own-times')), findsNothing);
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
    expect(find.text('10:20–12:10 · R101'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('timetable-item-c1-m1')), matching: find.text('第3–4節')), findsOneWidget);
    // 10:30: the calculus class is in progress.
    expect(find.descendant(of: find.byKey(const ValueKey('timetable-item-c1-m1')), matching: find.text('上課中')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('timetable-day-2')));
    await tester.pumpAndSettle();
    expect(find.text('這天沒有課'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('timetable-day-3')));
    await tester.pumpAndSettle();
    expect(find.text('13:20–15:10 · R101'), findsOneWidget);
    expect(find.text('第6–7節'), findsOneWidget);
    await tester.tap(find.text('微積分'));
    await pumpFrames(tester);
    expect(currentPath(c), '/courses/c1/live');
  });

  testWidgets('expanded: Mon–Fri grid with period rows, blocks with title / time / location, the current period today', (tester) async {
    final c = await openTimetable(tester, [calculus, algebra], size: const Size(1280, 900));
    expect(find.byKey(const ValueKey('timetable-week')), findsOneWidget);
    for (final d in [1, 2, 3, 4, 5]) {
      expect(find.byKey(ValueKey('timetable-head-$d')), findsOneWidget);
    }
    expect(find.byKey(const ValueKey('timetable-head-6')), findsNothing);
    expect(find.byKey(const ValueKey('timetable-head-0')), findsNothing);
    final block = find.byKey(const ValueKey('timetable-block-c1-m1'));
    expect(find.descendant(of: block, matching: find.text('微積分')), findsOneWidget);
    expect(find.descendant(of: block, matching: find.text('10:20–12:10')), findsOneWidget);
    expect(find.descendant(of: block, matching: find.text('R101')), findsOneWidget);
    // Row heads: label and time range; every row the same height; the block spans its two periods.
    final head = find.byKey(const ValueKey('timetable-period-0'));
    expect(find.descendant(of: head, matching: find.text('第1節')), findsOneWidget);
    expect(find.descendant(of: head, matching: find.text('08:10–09:00')), findsOneWidget);
    final row0 = tester.getRect(head);
    final row2 = tester.getRect(find.byKey(const ValueKey('timetable-period-2')));
    expect(tester.getRect(find.byKey(const ValueKey('timetable-period-13'))).height, closeTo(row0.height, 0.1));
    expect(tester.getRect(block).top, closeTo(row2.top, 2));
    expect(tester.getRect(block).height, closeTo(row0.height * 2, 3));
    // 10:30 is in the 3rd period: highlighted today (Monday) only.
    final current = find.byKey(const ValueKey('timetable-current-period'));
    expect(current, findsOneWidget);
    expect(tester.getRect(current).top, closeTo(row2.top, 0.5));
    expect(find.byKey(const ValueKey('timetable-now')), findsNothing);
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
    final weekend = withMeetings(courseSummary('c3', '週末班'), [meetingJson('m9', 6, 2, 3)]);
    final clash = withMeetings(courseSummary('c4', '通識'), [meetingJson('m8', 1, 3, 3)]);
    await openTimetable(tester, [calculus, weekend, clash], size: const Size(1280, 900));
    expect(find.byKey(const ValueKey('timetable-head-6')), findsOneWidget);
    expect(find.byKey(const ValueKey('timetable-head-0')), findsOneWidget);
    final a = tester.getRect(find.byKey(const ValueKey('timetable-block-c1-m1')));
    final b = tester.getRect(find.byKey(const ValueKey('timetable-block-c4-m8')));
    expect(a.overlaps(b), isFalse);
    expect(a.width, closeTo(b.width, 0.5));
  });

  testWidgets('rows follow the personal table; a course with its own table is placed by period, with its own times', (tester) async {
    const mine = [
      ['A', '08:00', '09:30'],
      ['B', '09:40', '11:10'],
      ['C', '11:20', '12:50'],
    ];
    const own = [
      ['1', '07:30', '08:20'],
      ['2', '08:30', '09:20'],
    ];
    final early = withMeetings(courseSummary('c5', '晨間課'), [
      meetingJson('m5', 2, 0, 1, location: 'B1', rows: own),
    ], periods: periodTable(rows: own, source: 'course'));
    await openTimetable(
      tester,
      [calculus, early],
      size: const Size(1280, 900),
      me: {
        ...meJson(),
        'periods': periodTable(rows: mine, source: 'user'),
      },
    );
    expect(find.descendant(of: find.byKey(const ValueKey('timetable-period-0')), matching: find.text('第A節')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('timetable-period-1')), matching: find.text('09:40–11:10')), findsOneWidget);
    // Calculus reaches the 7th period on Wednesday: numbered rows without times up to there.
    expect(find.descendant(of: find.byKey(const ValueKey('timetable-period-3')), matching: find.text('第4節')), findsOneWidget);
    expect(find.byKey(const ValueKey('timetable-period-6')), findsOneWidget);
    expect(find.byKey(const ValueKey('timetable-period-7')), findsNothing);
    // 10:30 is within B (09:40–11:10).
    expect(
      tester.getRect(find.byKey(const ValueKey('timetable-current-period'))).top,
      closeTo(tester.getRect(find.byKey(const ValueKey('timetable-period-1'))).top, 0.5),
    );
    final block = find.byKey(const ValueKey('timetable-block-c5-m5'));
    expect(tester.getRect(block).top, closeTo(tester.getRect(find.byKey(const ValueKey('timetable-period-0'))).top, 2));
    expect(find.descendant(of: block, matching: find.text('07:30–09:20')), findsOneWidget);
  });

  testWidgets('compact: the details of a course with its own table say so', (tester) async {
    const own = [
      ['1', '07:30', '08:20'],
      ['2', '08:30', '09:20'],
    ];
    final early = withMeetings(courseSummary('c5', '晨間課'), [
      meetingJson('m5', 2, 0, 1, rows: own),
    ], periods: periodTable(rows: own, source: 'course'));
    await openTimetable(tester, [early]);
    await tester.tap(find.byKey(const ValueKey('timetable-block-c5-m5')));
    await tester.pumpAndSettle();
    expect(find.text('週二 第1–2節（07:30–09:20）'), findsOneWidget);
    expect(find.byKey(const ValueKey('timetable-own-times')), findsOneWidget);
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
