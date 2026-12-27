import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/time/clock.dart';
import 'package:unicou_app/core/time/course_zone.dart';
import 'package:unicou_app/features/courses/course_models.dart';
import 'package:unicou_app/features/home/home_repository.dart';
import 'package:unicou_app/features/home/home_today.dart';
import 'package:unicou_app/features/periods/period_models.dart';
import 'package:unicou_app/features/timetable/own_week.dart';
import 'package:unicou_app/features/timetable/personal_timetable.dart';
import 'package:unicou_app/features/timetable/timetable_page.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../home/home_fixtures.dart';
import 'timetable_test.dart' show withMeetings;

/// Monday 2026-11-23 10:30 in Asia/Taipei.
final _now = DateTime.utc(2026, 11, 23, 2, 30);

CourseMeeting _m(int weekday, String from, String to) =>
    CourseMeeting(id: 'm', weekday: weekday, periodFrom: 2, periodTo: 3, startTime: from, endTime: to, location: 'R1');

void main() {
  final before = deviceUtcOffset;
  tearDown(() => deviceUtcOffset = before);
  void device(int hours) => deviceUtcOffset = (_) => Duration(hours: hours);

  List<(int, String, String)> own(CourseMeeting m, String? region, [DateTime? now]) => [
    for (final o in ownMeetings(m, region, (now ?? _now).millisecondsSinceEpoch))
      (o.meeting.weekday, o.meeting.startTime, o.meeting.endTime),
  ];

  test('the same clock: the meeting as it is', () {
    final m = _m(1, '10:20', '12:10');
    expect(ownMeetings(m, null, _now.millisecondsSinceEpoch).single.meeting, same(m));
    expect(ownMeetings(m, 'hk', _now.millisecondsSinceEpoch).single.moved, isFalse);
    expect(
      ownMeetings(const CourseMeeting(weekday: 1, periodFrom: 0, periodTo: 0), 'jp', _now.millisecondsSinceEpoch).single.moved,
      isFalse,
    );
  });

  test('another clock moves the time and the day', () {
    expect(own(_m(1, '10:20', '12:10'), 'jp'), [(1, '09:20', '11:10')]);
    device(-5);
    expect(own(_m(1, '10:20', '12:10'), null), [(0, '21:20', '23:10')]);
    expect(own(_m(0, '08:10', '09:00'), null), [(6, '19:10', '20:00')]);
    device(9);
    expect(own(_m(0, '22:00', '23:00'), null), [(0, '23:00', '24:00')], reason: 'it ends at midnight: one block');
    expect(own(_m(6, '23:00', '23:50'), null), [(0, '00:00', '00:50')]);
  });

  test('a class that runs past midnight is two, with keys of their own', () {
    device(-5);
    expect(own(_m(2, '12:20', '14:10'), null), [(1, '23:20', '24:00'), (2, '00:00', '01:10')]);
    final c = CourseSummary(id: 'c', title: 'c', role: CourseRole.student, meetings: [_m(2, '12:20', '14:10')]);
    final entries = timetableEntries([c], const [], _now.millisecondsSinceEpoch);
    expect(entries.map((e) => e.key).toSet(), hasLength(2));
    expect(timetableHourRange(PeriodTable.builtin, entries), (startHour: 0, endHour: 24));
    expect(meetingSpan(entries.last, PeriodTable.builtin), (startMin: 0, endMin: 70));
  });

  test('daylight saving time of the course counts in the week shown', () {
    // New York 10:00: 23:00 in Taipei in winter, 22:00 in summer.
    expect(own(_m(1, '10:00', '10:50'), 'us'), [(1, '23:00', '23:50')]);
    expect(own(_m(1, '10:00', '10:50'), 'us', DateTime.utc(2027, 7, 14)), [(1, '22:00', '22:50')]);
    // The week in which it changes (Sunday 2027-03-14): Friday is before, Sunday after.
    final week = DateTime.utc(2027, 3, 10, 12);
    expect(own(_m(5, '10:00', '10:50'), 'us', week), [(5, '23:00', '23:50')]);
    expect(own(_m(0, '10:00', '10:50'), 'us', week), [(0, '22:00', '22:50')]);
  });

  test("today's classes are those of the device's day, in the order they begin; hand-added ones stay", () {
    device(-5); // Sunday 21:30
    final c = CourseSummary(id: 'c', title: '微積分', role: CourseRole.student, meetings: [_m(1, '10:20', '12:10'), _m(0, '10:20', '12:10')]);
    final mine = PersonalEntry(title: '晨練', meeting: _m(0, '07:00', '08:00'));
    final rows = todayOnOwnClock([c], [mine], _now.millisecondsSinceEpoch);
    expect([for (final r in rows) (r.courseTitle, r.startTime, r.personal)], [('晨練', '07:00', true), ('微積分', '21:20', false)]);
    expect(rows.first.meetingId, 'm');
  });

  testWidgets('the week and the details of a course in Japan, seen in Taiwan', (tester) async {
    final jp = {
      ...withMeetings(courseSummary('c1', '微積分'), [meetingJson('m1', 1, 2, 3, location: 'R101')]),
      'region': 'jp',
    };
    final api = await signedInApi(courseRoutes(list: [jp]));
    await bootApp(tester, api, location: '/timetable', size: const Size(390, 900), extra: [clockProvider.overrideWithValue(() => _now)]);
    await tester.tap(find.byKey(const ValueKey('timetable-block-c1-m1')));
    await tester.pumpAndSettle();
    expect(find.text('週一 09:20–11:10'), findsOneWidget);
    final theirs = tester.widget<Text>(find.byKey(const ValueKey('timetable-details-course-time'))).data!;
    expect(theirs, allOf(startsWith('課程時間 週一'), contains('10:20–12:10'), endsWith('（東京）')));
  });

  testWidgets('Home abroad: today follows the course list that comes with every read, with no request for it', (tester) async {
    device(-5); // Sunday 21:30
    var from = '10:20';
    Map<String, dynamic> meeting() => {...meetingJson('m1', 1, 2, 3, location: 'R101'), 'start_time': from, 'end_time': '12:10'};
    final api = await signedInApi({
      ...courseRoutes(),
      'GET /me/home': (o) async => json({
        ...homeJson(serverNow: _now.millisecondsSinceEpoch, today: [today('m1', 2, 3, from, '12:10')]),
        if (o.queryParameters['courses'] == '1')
          'courses': {
            'results': [
              withMeetings(courseSummary('c1', '微積分'), [meeting()]),
            ],
          },
      }),
    });
    final c = await bootApp(tester, api, extra: [clockProvider.overrideWithValue(() => _now)]);
    expect(find.textContaining('21:20–23:10'), findsOneWidget);
    expect(find.textContaining('第'), findsNothing, reason: 'the periods are those over there');
    from = '11:20';
    c.invalidate(homeProvider);
    await tester.pumpAndSettle();
    expect(find.textContaining('22:20–23:10'), findsOneWidget);
    expect(api.calls('GET', '/courses'), isEmpty);
  });
}
