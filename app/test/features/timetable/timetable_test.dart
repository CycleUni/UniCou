import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/theme/app_colors.dart';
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
    // Visible rows: at least periods 1–8, one spare row below the last meeting, never beyond what exists.
    expect(timetableRowRange(PeriodTable.builtin, entries), (first: 0, end: 8));
    expect(timetableRowRange(short, entries), (first: 0, end: 7));
    final late = timetableEntries([
      CourseSummary.fromJson(withMeetings(courseSummary('c6', '夜間課'), [meetingJson('m6', 2, 9, 10)])),
    ]);
    expect(timetableRowRange(PeriodTable.builtin, late), (first: 0, end: 12));
    final last = timetableEntries([
      CourseSummary.fromJson(withMeetings(courseSummary('c7', '最後一節'), [meetingJson('m7', 2, 12, 13)])),
    ]);
    expect(timetableRowRange(PeriodTable.builtin, last), (first: 0, end: 14));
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
    expect(find.descendant(of: find.byKey(const ValueKey('timetable-details-c1-m1')), matching: find.text('R101')), findsOneWidget);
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

  testWidgets('expanded: Mon–Fri ruled grid; cells merge their periods; room tag bottom-left; the current period marked', (tester) async {
    final c = await openTimetable(tester, [calculus, algebra], size: const Size(1280, 900));
    expect(find.byKey(const ValueKey('timetable-week')), findsOneWidget);
    for (final d in [1, 2, 3, 4, 5]) {
      expect(find.byKey(ValueKey('timetable-head-$d')), findsOneWidget);
    }
    expect(find.byKey(const ValueKey('timetable-head-6')), findsNothing);
    expect(find.byKey(const ValueKey('timetable-head-0')), findsNothing);
    final block = find.byKey(const ValueKey('timetable-block-c1-m1'));
    expect(find.descendant(of: block, matching: find.text('微積分')), findsOneWidget);
    // Room: a small tag in the cell's bottom-left corner.
    final room = find.byKey(const ValueKey('timetable-room-c1-m1'));
    expect(find.descendant(of: room, matching: find.text('R101')), findsOneWidget);
    final blockRect = tester.getRect(block);
    expect(tester.getRect(room).bottom, closeTo(blockRect.bottom - 3, 1));
    expect(tester.getRect(room).left, lessThan(blockRect.left + 12));
    // Row heads: number and time range; every row the same height; the cell spans its two periods.
    final head = find.byKey(const ValueKey('timetable-period-0'));
    expect(find.descendant(of: head, matching: find.text('第1節')), findsOneWidget);
    expect(find.descendant(of: head, matching: find.text('08:10–09:00')), findsOneWidget);
    final row0 = tester.getRect(head);
    final row2 = tester.getRect(find.byKey(const ValueKey('timetable-period-2')));
    expect(tester.getRect(find.byKey(const ValueKey('timetable-period-7'))).height, closeTo(row0.height, 0.1));
    expect(blockRect.top, closeTo(row2.top, 1));
    expect(blockRect.height, closeTo(row0.height * 2, 1.5));
    // Auto zoom: periods 1–8 only (nothing meets later); no current-period band, only the square at period 3.
    expect(find.byKey(const ValueKey('timetable-period-8')), findsNothing);
    expect(find.byKey(const ValueKey('timetable-current-period')), findsNothing);
    final now = find.byKey(const ValueKey('timetable-now'));
    expect(now, findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('timetable-period-2')), matching: now), findsOneWidget);
    // Today (Monday) head: accent underline; another day: none.
    BoxDecoration headDeco(int d) => tester.widget<Container>(find.byKey(ValueKey('timetable-head-$d'))).decoration! as BoxDecoration;
    expect(headDeco(1).border!.bottom.color, (tester.element(block) as BuildContext).appColors.accent);
    expect(headDeco(1).border!.bottom.width, 2);
    expect(headDeco(2).border!.bottom.color, Colors.transparent);
    expect(headDeco(1).color, isNull);
    // The page has no grid lines; today's column carries a faint wash, spanning the column width of its head.
    final wash = find.byKey(const ValueKey('timetable-today-wash'));
    expect(wash, findsOneWidget);
    expect(tester.getRect(wash).left, closeTo(tester.getRect(find.byKey(const ValueKey('timetable-head-1'))).left, 1));
    expect(tester.getRect(wash).width, closeTo(tester.getRect(find.byKey(const ValueKey('timetable-head-1'))).width, 1));
    // The class in progress (calculus, 10:30) has a brick frame; the others none.
    BorderSide frame(String key) => (tester.widget<Material>(find.byKey(ValueKey(key))).shape! as RoundedRectangleBorder).side;
    expect(frame('timetable-block-c1-m1').color, (tester.element(block) as BuildContext).appColors.brick);
    expect(frame('timetable-block-c1-m1').width, 1.5);
    expect(frame('timetable-block-c1-m2').style, BorderStyle.none);
    // Same course, same colour; another course, another colour.
    Color colour(String key) => tester.widget<Material>(find.byKey(ValueKey(key))).color!;
    expect(colour('timetable-block-c1-m1'), colour('timetable-block-c1-m2'));
    expect(colour('timetable-block-c1-m1'), isNot(colour('timetable-block-c2-m3')));
    // The 10:20 cell sits below the 08:10 one.
    expect(tester.getTopLeft(block).dy, greaterThan(tester.getTopLeft(find.byKey(const ValueKey('timetable-block-c2-m3'))).dy));

    await tester.tap(block);
    await pumpFrames(tester);
    expect(currentPath(c), '/courses/c1/live');
  });

  testWidgets('a meeting without a room has no tag; late meetings extend the rows by one spare period', (tester) async {
    final night = withMeetings(courseSummary('c6', '夜間課'), [meetingJson('m6', 2, 9, 10)]);
    await openTimetable(tester, [night], size: const Size(1280, 900));
    expect(find.byKey(const ValueKey('timetable-room-c6-m6')), findsNothing);
    expect(find.byKey(const ValueKey('timetable-period-11')), findsOneWidget);
    expect(find.byKey(const ValueKey('timetable-period-12')), findsNothing);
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
    // Calculus reaches the 7th period on Wednesday: numbered rows without times, down to the 7th (nothing beyond what exists).
    expect(find.descendant(of: find.byKey(const ValueKey('timetable-period-3')), matching: find.text('第4節')), findsOneWidget);
    expect(find.byKey(const ValueKey('timetable-period-6')), findsOneWidget);
    expect(find.byKey(const ValueKey('timetable-period-7')), findsNothing);
    // 10:30 is within B (09:40–11:10): the now square sits in its row.
    expect(
      find.descendant(of: find.byKey(const ValueKey('timetable-period-1')), matching: find.byKey(const ValueKey('timetable-now'))),
      findsOneWidget,
    );
    final block = find.byKey(const ValueKey('timetable-block-c5-m5'));
    expect(tester.getRect(block).top, closeTo(tester.getRect(find.byKey(const ValueKey('timetable-period-0'))).top, 2));
    expect(find.descendant(of: block, matching: find.text('B1')), findsOneWidget);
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

  test('CourseSummary / CourseDetail read owner_name; missing or null is null', () {
    expect(CourseSummary.fromJson({...courseSummary('c1', '微積分', role: 'student'), 'owner_name': '王老師'}).ownerName, '王老師');
    expect(CourseSummary.fromJson(courseSummary('c1', '微積分')).ownerName, isNull);
    expect(CourseSummary.fromJson({...courseSummary('c1', '微積分'), 'owner_name': null}).ownerName, isNull);
    expect(CourseDetail.fromJson({...courseDetail(), 'owner_name': '王老師'}).ownerName, '王老師');
    expect(CourseDetail.fromJson(courseDetail()).ownerName, isNull);
  });

  testWidgets('expanded: the cell shows the instructor under the title only when there is one', (tester) async {
    final taught = withMeetings(courseSummary('c1', '微積分', role: 'student', ownerName: '王老師'), [
      meetingJson('m1', 1, 2, 3, location: 'R101'),
    ]);
    await openTimetable(tester, [taught, algebra], size: const Size(1280, 900));
    final owner = find.byKey(const ValueKey('timetable-owner-c1-m1'));
    expect(find.descendant(of: find.byKey(const ValueKey('timetable-block-c1-m1')), matching: find.text('王老師')), findsOneWidget);
    expect(tester.widget<Text>(owner).style?.fontSize, 11);
    expect(tester.getRect(owner).top, greaterThanOrEqualTo(tester.getRect(find.text('微積分')).bottom - 1));
    // The room tag stays bottom-left.
    final blockRect = tester.getRect(find.byKey(const ValueKey('timetable-block-c1-m1')));
    expect(tester.getRect(find.byKey(const ValueKey('timetable-room-c1-m1'))).bottom, closeTo(blockRect.bottom - 3, 1));
    // No owner_name: no line at all.
    expect(find.byKey(const ValueKey('timetable-owner-c2-m3')), findsNothing);
  });

  testWidgets('compact: the details sheet lists the instructor; none without a name', (tester) async {
    final taught = withMeetings(courseSummary('c1', '微積分', role: 'student', ownerName: '王老師'), [
      meetingJson('m1', 1, 2, 3, location: 'R101'),
    ]);
    await openTimetable(tester, [taught, algebra]);
    await tester.tap(find.byKey(const ValueKey('timetable-block-c1-m1')));
    await tester.pumpAndSettle();
    expect(find.text('老師 王老師'), findsOneWidget);
  });

  testWidgets('compact: no instructor row in the details sheet without a name', (tester) async {
    await openTimetable(tester, [calculus, algebra]);
    await tester.tap(find.byKey(const ValueKey('timetable-block-c2-m3')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('timetable-details-instructor')), findsNothing);
  });
}
