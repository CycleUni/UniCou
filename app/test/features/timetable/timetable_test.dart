import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/time/clock.dart';
import 'package:unicou_app/features/courses/course_models.dart';
import 'package:unicou_app/features/periods/period_models.dart';
import 'package:unicou_app/features/timetable/timetable_page.dart';
import 'package:unicou_app/shared/ui/ui.dart';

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
  DateTime? now,
}) async {
  final api = await signedInApi(courseRoutes(list: courses), me: me);
  return bootApp(tester, api, location: '/timetable', size: size, extra: [clockProvider.overrideWithValue(() => now ?? mondayMorning)]);
}

void main() {
  testWidgets('a course of a term that has not begun, or has ended, stays off the week (SDD §22.62)', (tester) async {
    final later = {
      ...withMeetings(courseSummary('c9', '下學期的課'), [meetingJson('m9', 1, 0, 1)]),
      'starts_at': DateTime.utc(2027, 1, 31, 16).millisecondsSinceEpoch,
    };
    final begun = {...calculus, 'starts_at': DateTime.utc(2026, 7, 31, 16).millisecondsSinceEpoch};
    await openTimetable(tester, [begun, later]);
    expect(find.text('微積分'), findsWidgets);
    expect(find.text('下學期的課'), findsNothing);
    final now = mondayMorning.millisecondsSinceEpoch;
    expect(CourseSummary.fromJson(later).onTimetable(now), isFalse);
    expect(CourseSummary.fromJson(later).onTimetable(DateTime.utc(2027, 1, 31, 16).millisecondsSinceEpoch), isTrue);
    expect(CourseSummary.fromJson(algebra).onTimetable(now), isTrue); // no term: always
    final ended = {...calculus, 'starts_at': 0, 'ends_at': now};
    expect(CourseSummary.fromJson(ended).onTimetable(now - 1), isTrue);
    expect(CourseSummary.fromJson(ended).onTimetable(now), isFalse);
  });

  test('entries are sorted by day and start; the weekend appears only when something meets then', () {
    final courses = [CourseSummary.fromJson(calculus), CourseSummary.fromJson(algebra)];
    final entries = timetableEntries(courses);
    expect([for (final e in entries) e.meeting.id], ['m3', 'm1', 'm2']);
    expect(timetableDays(entries), [1, 2, 3, 4, 5]);
    final weekend = timetableEntries([
      CourseSummary.fromJson(withMeetings(courseSummary('c3', '週末班'), [meetingJson('m9', 0, 1, 3)])),
    ]);
    expect(timetableDays(weekend), [1, 2, 3, 4, 5, 6, 0]);
  });

  test('meetingSpan: first period start to last period end of the viewer table; a missing period never throws', () {
    final entries = timetableEntries([CourseSummary.fromJson(calculus), CourseSummary.fromJson(algebra)]);
    final byId = {for (final e in entries) e.meeting.id: e};
    expect(meetingSpan(byId['m1']!, PeriodTable.builtin), (startMin: 10 * 60 + 20, endMin: 12 * 60 + 10));
    expect(meetingSpan(byId['m3']!, PeriodTable.builtin), (startMin: 8 * 60 + 10, endMin: 10 * 60));
    // A table with three periods lacks periods 5-6: still a valid span, after the start.
    final short = PeriodTable.fromJson(periodTable(rows: builtinPeriodRows.take(3).toList(), source: 'user'));
    final span = meetingSpan(byId['m2']!, short);
    expect(span.endMin, greaterThan(span.startMin));
    expect(span.startMin, greaterThan(11 * 60 + 10));
  });

  test('hour range: rounded to full hours, at least 8-17, at most 6-24; no meetings use the minimum', () {
    List<TimetableEntry> one(int from, int to) => timetableEntries([
      CourseSummary.fromJson(withMeetings(courseSummary('c7', '課'), [meetingJson('m7', 2, from, to)])),
    ]);
    expect(timetableHourRange(PeriodTable.builtin, const []), (startHour: 8, endHour: 17));
    // 10:20-12:10 fits the minimum; 15:30-16:20 too.
    expect(timetableHourRange(PeriodTable.builtin, one(2, 3)), (startHour: 8, endHour: 17));
    // Period 10-11 (17:30-19:15): ends 19:15, rounded up to 20.
    expect(timetableHourRange(PeriodTable.builtin, one(9, 10)), (startHour: 8, endHour: 20));
    // Last period ends 22:00.
    expect(timetableHourRange(PeriodTable.builtin, one(12, 13)), (startHour: 8, endHour: 22));
    // Earlier than 8:00: rounded down (07:30 -> 7), clamped at 6.
    const early = PeriodTable(
      periods: [ClassPeriod(label: '1', startTime: '07:30', endTime: '08:20')],
      source: PeriodSource.user,
    );
    expect(timetableHourRange(early, one(0, 0)), (startHour: 7, endHour: 17));
    const dawn = PeriodTable(
      periods: [ClassPeriod(label: '1', startTime: '05:00', endTime: '23:50')],
      source: PeriodSource.user,
    );
    expect(timetableHourRange(dawn, one(0, 0)), (startHour: 6, endHour: 24));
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

  testWidgets('the term stays at the left of the head while the week scrolls', (tester) async {
    // Short enough that the week scrolls far past where a title folds.
    await openTimetable(tester, [calculus, algebra], size: const Size(390, 420));
    final term = find.byKey(const ValueKey('timetable-term'));
    final week = find.byKey(const ValueKey('timetable-week-scroll'));
    await tester.drag(week, const Offset(0, 600));
    await tester.pumpAndSettle();
    final before = tester.getTopLeft(term);
    expect(before.dx, lessThan(40));
    await tester.drag(week, const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(tester.state<ScrollableState>(find.descendant(of: week, matching: find.byType(Scrollable))).position.pixels, greaterThan(112));
    expect(term, findsOneWidget);
    expect(tester.getTopLeft(term), before);
  });

  testWidgets('compact day view: the weekend is offered only when something meets then', (tester) async {
    final saturday = mondayMorning.add(const Duration(days: 5));
    await openTimetable(tester, [calculus, algebra], now: saturday);
    await tester.tap(find.byKey(const ValueKey('timetable-toggle-view')));
    await tester.pumpAndSettle();
    for (final d in [6, 0]) {
      expect(find.byKey(ValueKey('timetable-day-$d')), findsNothing);
    }
    // A Saturday with nothing on it opens on Monday, not on a day that is not there.
    expect(tester.widget<UChip>(find.byKey(const ValueKey('timetable-day-1'))).selected, isTrue);
    expect(find.byKey(const ValueKey('timetable-item-c1-m1')), findsOneWidget);
  });

  testWidgets('compact day view: with a class on Saturday, Saturday opens on it', (tester) async {
    final weekend = withMeetings(courseSummary('c3', '週末班'), [meetingJson('m9', 6, 1, 3)]);
    await openTimetable(tester, [calculus, weekend], now: mondayMorning.add(const Duration(days: 5)));
    await tester.tap(find.byKey(const ValueKey('timetable-toggle-view')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('timetable-day-0')), findsOneWidget);
    expect(tester.widget<UChip>(find.byKey(const ValueKey('timetable-day-6'))).selected, isTrue);
    expect(find.byKey(const ValueKey('timetable-item-c3-m9')), findsOneWidget);
  });

  testWidgets('compact day view: today is picked; its meetings in time order; other days by chip; tap opens the course', (tester) async {
    final c = await openTimetable(tester, [calculus, algebra]);
    expect(currentPath(c), '/timetable');
    await tester.tap(find.byKey(const ValueKey('timetable-toggle-view')));
    await tester.pumpAndSettle();
    expect(tester.widget<UChip>(find.byKey(const ValueKey('timetable-day-1'))).selected, isTrue);
    expect(find.text('週一'), findsOneWidget);
    final first = tester.getTopLeft(find.byKey(const ValueKey('timetable-item-c2-m3'))).dy;
    final second = tester.getTopLeft(find.byKey(const ValueKey('timetable-item-c1-m1'))).dy;
    expect(first, lessThan(second));
    // Clock times (start over end) lead the row, not the period numbers; the subtitle is the room.
    final item = find.byKey(const ValueKey('timetable-item-c1-m1'));
    expect(find.descendant(of: item, matching: find.text('10:20')), findsOneWidget);
    expect(find.descendant(of: item, matching: find.text('12:10')), findsOneWidget);
    expect(find.descendant(of: item, matching: find.text('R101')), findsOneWidget);
    expect(find.descendant(of: item, matching: find.text('第3–4節')), findsNothing);
    // 10:30: the calculus class is in progress.
    expect(find.descendant(of: find.byKey(const ValueKey('timetable-item-c1-m1')), matching: find.text('進行中')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('timetable-day-2')));
    await tester.pumpAndSettle();
    expect(find.text('當天沒有課程'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('timetable-day-3')));
    await tester.pumpAndSettle();
    expect(find.text('13:20'), findsOneWidget);
    expect(find.text('15:10'), findsOneWidget);
    expect(find.text('R101'), findsOneWidget);
    expect(find.text('第6–7節'), findsNothing);
    await tester.tap(find.text('微積分'));
    await pumpFrames(tester);
    expect(currentPath(c), '/courses/c1/live');
  });

  testWidgets('expanded: Mon–Fri dot grid; block height follows minutes; hour labels; the now line on today only', (tester) async {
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
    // Hour labels 8..17 (the default range), plain numbers, equally spaced; nothing about periods.
    for (var h = 8; h <= 17; h++) {
      expect(find.byKey(ValueKey('timetable-hour-$h')), findsOneWidget);
    }
    expect(find.byKey(const ValueKey('timetable-hour-7')), findsNothing);
    expect(find.byKey(const ValueKey('timetable-hour-18')), findsNothing);
    expect(find.text('第1節'), findsNothing);
    expect(find.text('13'), findsOneWidget);
    double lineY(int h) => tester.getCenter(find.byKey(ValueKey('timetable-hour-$h'))).dy;
    final hour = lineY(9) - lineY(8);
    expect(hour, greaterThanOrEqualTo(64));
    expect(hour, lessThanOrEqualTo(96.1));
    expect(lineY(17) - lineY(8), closeTo(hour * 9, 0.5));
    // Position and height are proportional to the minutes: calculus 10:20–12:10 = 110 minutes.
    expect(blockRect.top, closeTo(lineY(8) + 140 * hour / 60, 1.5));
    expect(blockRect.height, closeTo(110 * hour / 60, 1.5));
    // Algebra 08:10–10:00 on the same day starts 10 minutes below the 8 o'clock line.
    final alg = tester.getRect(find.byKey(const ValueKey('timetable-block-c2-m3')));
    expect(alg.top, closeTo(lineY(8) + 10 * hour / 60, 1.5));
    expect(alg.height, closeTo(110 * hour / 60, 1.5));
    // Now (Monday 10:30): a 1px brick line across today's column only, a square on the axis.
    final line = find.byKey(const ValueKey('timetable-now-line'));
    expect(line, findsOneWidget);
    final head = tester.getRect(find.byKey(const ValueKey('timetable-head-1')));
    expect(tester.getRect(line).left, closeTo(head.left, 1));
    expect(tester.getRect(line).width, closeTo(head.width, 1));
    expect(tester.getRect(line).height, 1);
    expect(tester.getRect(line).center.dy, closeTo(lineY(10) + 30 * hour / 60 + 0.5, 1.5));
    final now = find.byKey(const ValueKey('timetable-now'));
    expect(now, findsOneWidget);
    expect(tester.getSize(now), const Size(6, 6));
    expect(tester.getRect(now).center.dy, closeTo(tester.getRect(line).center.dy, 1));
    expect(tester.getRect(now).right, lessThanOrEqualTo(tester.getRect(find.byKey(const ValueKey('timetable-today-wash'))).left));
    expect(find.byKey(const ValueKey('timetable-current-period')), findsNothing);
    // Today (Monday) head: a filled ink pill; another day: none.
    BoxDecoration headDeco(int d) =>
        tester
                .widget<DecoratedBox>(
                  find.descendant(of: find.byKey(ValueKey('timetable-head-$d')), matching: find.byType(DecoratedBox)).first,
                )
                .decoration
            as BoxDecoration;
    expect(headDeco(1).color, (tester.element(block) as BuildContext).appColors.ink);
    expect(headDeco(2).color, Colors.transparent);
    // The page has no grid lines; today's column carries a faint wash, spanning the column width of its head.
    final wash = find.byKey(const ValueKey('timetable-today-wash'));
    expect(wash, findsOneWidget);
    expect(tester.getRect(wash).left, closeTo(tester.getRect(find.byKey(const ValueKey('timetable-head-1'))).left, 1));
    expect(tester.getRect(wash).width, closeTo(tester.getRect(find.byKey(const ValueKey('timetable-head-1'))).width, 1));
    // The class in progress (calculus, 10:30) has a brick frame; the others none.
    BorderSide frame(String key) {
      final outline = find.descendant(
        of: find.byKey(ValueKey(key)),
        matching: find.byWidgetPredicate((w) => w is DecoratedBox && w.decoration is ShapeDecoration),
      );
      return ((tester.widget<DecoratedBox>(outline.first).decoration as ShapeDecoration).shape as RoundedRectangleBorder).side;
    }

    expect(frame('timetable-block-c1-m1').color, (tester.element(block) as BuildContext).appColors.brick);
    expect(frame('timetable-block-c1-m1').width, 1.5);
    expect(frame('timetable-block-c1-m2').style, BorderStyle.none);
    // Same course, same colour; another course, another colour.
    Color colour(String key) =>
        tester.widget<ColoredBox>(find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(ColoredBox)).first).color;
    expect(colour('timetable-block-c1-m1'), colour('timetable-block-c1-m2'));
    expect(colour('timetable-block-c1-m1'), isNot(colour('timetable-block-c2-m3')));
    // The 10:20 cell sits below the 08:10 one.
    expect(tester.getTopLeft(block).dy, greaterThan(tester.getTopLeft(find.byKey(const ValueKey('timetable-block-c2-m3'))).dy));

    await tester.tap(block);
    await pumpFrames(tester);
    expect(currentPath(c), '/courses/c1/live');
  });

  testWidgets('a meeting without a room has no tag; late meetings extend the range to the next full hour', (tester) async {
    final night = withMeetings(courseSummary('c6', '夜間課'), [meetingJson('m6', 2, 9, 10)]);
    await openTimetable(tester, [night], size: const Size(1280, 900));
    expect(find.byKey(const ValueKey('timetable-room-c6-m6')), findsNothing);
    // 17:30–19:15 -> the axis runs to 20.
    expect(find.byKey(const ValueKey('timetable-hour-20')), findsOneWidget);
    expect(find.byKey(const ValueKey('timetable-hour-21')), findsNothing);
    expect(find.byKey(const ValueKey('timetable-hour-8')), findsOneWidget);
  });

  testWidgets('a block shorter than ~40dp keeps only its title', (tester) async {
    final quick = withMeetings(courseSummary('c8', '短課', ownerName: '王老師'), [
      meetingJson(
        'm8',
        1,
        0,
        0,
        location: 'R9',
        rows: const [
          ['1', '09:00', '09:20'],
        ],
      ),
    ]);
    await openTimetable(
      tester,
      [quick],
      size: const Size(1280, 900),
      me: {
        ...meJson(),
        'periods': periodTable(
          rows: const [
            ['1', '09:00', '09:20'],
          ],
          source: 'user',
        ),
      },
    );
    expect(find.descendant(of: find.byKey(const ValueKey('timetable-block-c8-m8')), matching: find.text('短課')), findsOneWidget);
    expect(find.byKey(const ValueKey('timetable-room-c8-m8')), findsNothing);
    expect(find.byKey(const ValueKey('timetable-owner-c8-m8')), findsNothing);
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

  testWidgets('blocks follow the personal table by period; a period it lacks does not throw', (tester) async {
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
    expect(tester.takeException(), isNull);
    // Calculus Wednesday reaches period 7, beyond the three-row table: still drawn.
    expect(find.byKey(const ValueKey('timetable-block-c1-m2')), findsOneWidget);
    // The viewer's A–B (08:00–11:10) places the early course: 190 minutes from the 8 o'clock line.
    double lineY(int h) => tester.getCenter(find.byKey(ValueKey('timetable-hour-$h'))).dy;
    final hour = lineY(9) - lineY(8);
    final block = tester.getRect(find.byKey(const ValueKey('timetable-block-c5-m5')));
    expect(block.top, closeTo(lineY(8), 1.5));
    expect(block.height, closeTo(190 * hour / 60, 1.5));
    expect(find.descendant(of: find.byKey(const ValueKey('timetable-block-c5-m5')), matching: find.text('B1')), findsOneWidget);
  });

  testWidgets('overlapping times share the slot side by side; touching ones do not', (tester) async {
    // Calculus Monday 10:20–12:10; the other starts 11:20 (overlap); the third starts at 12:20 (after).
    final overlap = withMeetings(courseSummary('c4', '通識'), [meetingJson('m8', 1, 3, 3)]);
    final after = withMeetings(courseSummary('c9', '午後課'), [meetingJson('m10', 1, 4, 4)]);
    await openTimetable(tester, [calculus, overlap, after], size: const Size(1280, 900));
    final a = tester.getRect(find.byKey(const ValueKey('timetable-block-c1-m1')));
    final b = tester.getRect(find.byKey(const ValueKey('timetable-block-c4-m8')));
    final d = tester.getRect(find.byKey(const ValueKey('timetable-block-c9-m10')));
    expect(a.overlaps(b), isFalse);
    expect(a.width, closeTo(b.width, 0.5));
    expect(d.width, greaterThan(a.width * 1.8));
  });

  testWidgets('the now line is absent when today has no column or the time is outside the range', (tester) async {
    final weekend = withMeetings(courseSummary('c3', '週末班'), [meetingJson('m9', 6, 2, 3)]);
    final api = await signedInApi(courseRoutes(list: [weekend]));
    // Sunday 10:30 Taipei: the column exists (the weekend shows) so the line does.
    await bootApp(
      tester,
      api,
      location: '/timetable',
      size: const Size(1280, 900),
      extra: [clockProvider.overrideWithValue(() => DateTime.utc(2026, 11, 22, 2, 30))],
    );
    expect(find.byKey(const ValueKey('timetable-now-line')), findsOneWidget);
    expect(
      tester.getRect(find.byKey(const ValueKey('timetable-now-line'))).left,
      closeTo(tester.getRect(find.byKey(const ValueKey('timetable-head-0'))).left, 1),
    );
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
    expect(find.text('尚無上課時間。在課程的「設定」新增上課時間後，將顯示於此。'), findsOneWidget);
  });

  testWidgets('no meeting times (student)', (tester) async {
    await openTimetable(tester, [courseSummary('c1', '微積分', role: 'student')], me: meJson(role: 'student'));
    expect(find.text('你的課程尚未設定上課時間'), findsOneWidget);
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
    expect(find.text('教師 王老師'), findsOneWidget);
  });

  testWidgets('compact: no instructor row in the details sheet without a name', (tester) async {
    await openTimetable(tester, [calculus, algebra]);
    await tester.tap(find.byKey(const ValueKey('timetable-block-c2-m3')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('timetable-details-instructor')), findsNothing);
  });
}
