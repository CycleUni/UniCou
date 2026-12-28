import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/features/courses/course_models.dart';
import 'package:unicou_app/features/courses/meetings_editor.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

const tall = Size(1280, 2400);

CourseMeeting m(int weekday, int from, int to, [String? location]) =>
    CourseMeeting(weekday: weekday, periodFrom: from, periodTo: to, location: location);

Future<FakeApi> settingsApi(List<Map<String, dynamic>> meetings, {Routes extra = const {}, Map<String, dynamic>? periods}) => signedInApi({
  ...courseRoutes(),
  'GET /courses/c1': (o) async => json({...courseDetail(), 'meetings': meetings, 'periods': periods ?? periodTable()}),
  ...extra,
});

Future<void> choose(WidgetTester tester, Key dropdown, String item) async {
  await tester.tap(find.byKey(dropdown));
  await tester.pumpAndSettle();
  await tester.tap(find.text(item).last);
  await tester.pumpAndSettle();
}

void main() {
  group('validateMeetings (same rules as the backend)', () {
    test('periods inside the table, first ≤ last', () {
      expect(validateMeetings([m(1, 2, 3)], 14, 14), isEmpty);
      expect(validateMeetings([m(1, 3, 2)], 14, 14), {'meetings.0.period_to': 'courses.validation.meetingPeriodOrder'});
      expect(validateMeetings([m(1, 12, 14)], 14, 14), {'meetings.0.period_to': 'courses.validation.meetingPeriodRange'});
      expect(validateMeetings([m(1, 14, 15)], 14, 14), {'meetings.0.period_from': 'courses.validation.meetingPeriodRange'});
    });

    test('sharing a period on the same day is refused, touching is fine, other days do not matter', () {
      expect(validateMeetings([m(1, 0, 1), m(1, 2, 3), m(2, 0, 1)], 14, 14), isEmpty);
      expect(validateMeetings([m(1, 0, 2), m(1, 2, 3)], 14, 14), {'meetings.1': 'courses.validation.meetingsOverlap'});
    });

    test('at most the policy maximum; location length', () {
      expect(validateMeetings([m(1, 0, 0), m(1, 1, 1), m(1, 2, 2)], 2, 14), {'meetings': 'courses.validation.meetingsTooMany'});
      expect(validateMeetings([m(1, 0, 1, 'x' * 51)], 14, 14), {'meetings.0.location': 'courses.validation.meetingLocationTooLong'});
    });
  });

  testWidgets('edit: existing rows, add one, pick day and periods (label + time), location → PUT replaces all', (tester) async {
    Map<String, dynamic>? sent;
    final api = await settingsApi(
      [meetingJson('m1', 1, 2, 3, location: 'R101')],
      extra: {
        'PUT /courses/c1/meetings': (o) async {
          sent = bodyOf(o);
          return json({'periods': periodTable(), 'meetings': <Object>[]});
        },
      },
    );
    await bootApp(tester, api, location: '/courses/c1/settings', size: tall);
    expect(find.text('上課時間'), findsWidgets);
    expect(find.text('第3節 10:20'), findsOneWidget);
    expect(find.text('第4節 12:10'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('meeting-add')));
    await tester.pumpAndSettle();
    // A new row continues after the last one: Monday 5–6.
    expect(find.byKey(const ValueKey('meeting-row-1')), findsOneWidget);
    expect(find.text('第5節 12:20'), findsOneWidget);
    expect(find.text('第6節 14:10'), findsOneWidget);
    await choose(tester, const ValueKey('meeting-weekday-1'), '週四');
    await choose(tester, const ValueKey('meeting-to-1'), '第8節 16:20');
    // Moving the first period past the last one moves the last one along.
    await choose(tester, const ValueKey('meeting-from-1'), '第9節 16:30');
    expect(find.text('第9節 17:20'), findsOneWidget);
    await choose(tester, const ValueKey('meeting-from-1'), '第6節 13:20');
    await tester.enterText(find.byKey(const ValueKey('meeting-location-1')), ' 理學院 204 ');

    await tester.tap(find.byKey(const ValueKey('meetings-save')));
    await tester.pumpAndSettle();
    expect(sent, {
      'meetings': [
        {'weekday': 1, 'period_from': 2, 'period_to': 3, 'location': 'R101'},
        {'weekday': 4, 'period_from': 5, 'period_to': 8, 'location': '理學院 204'},
      ],
    });
    expect(find.text('已儲存上課時間'), findsOneWidget);
  });

  testWidgets('the dropdowns follow the course table: custom labels and times', (tester) async {
    const rows = [
      ['A', '08:00', '09:30'],
      ['B', '09:40', '11:10'],
      ['午休', '12:00', '13:00'],
    ];
    final api = await settingsApi([meetingJson('m1', 2, 0, 1, rows: rows)], periods: periodTable(rows: rows, source: 'course'));
    await bootApp(tester, api, location: '/courses/c1/settings', size: tall);
    expect(find.text('第A節 08:00'), findsOneWidget);
    expect(find.text('第B節 11:10'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('meeting-to-0')));
    await tester.pumpAndSettle();
    expect(find.text('午休 13:00'), findsWidgets);
  });

  testWidgets('remove a row; saving an empty list clears the times', (tester) async {
    Map<String, dynamic>? sent;
    final api = await settingsApi(
      [meetingJson('m1', 1, 2, 3)],
      extra: {
        'PUT /courses/c1/meetings': (o) async {
          sent = bodyOf(o);
          return json({'periods': periodTable(), 'meetings': <Object>[]});
        },
      },
    );
    await bootApp(tester, api, location: '/courses/c1/settings', size: tall);
    await tester.tap(find.byKey(const ValueKey('meeting-remove-0')));
    await tester.pumpAndSettle();
    expect(find.text('尚未設定上課時間'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('meetings-save')));
    await tester.pumpAndSettle();
    expect(sent, {'meetings': <Object>[]});
  });

  testWidgets('client checks: overlap and periods outside the table show on their rows and nothing is sent', (tester) async {
    // The course table has 14 periods; the third meeting ends in a 16th (the table was shortened elsewhere).
    final api = await settingsApi([
      meetingJson('a', 1, 0, 2),
      meetingJson('b', 1, 2, 3),
      {...meetingJson('c', 2, 12, 13), 'period_to': 15},
    ]);
    await bootApp(tester, api, location: '/courses/c1/settings', size: tall);
    await tester.tap(find.byKey(const ValueKey('meetings-save')));
    await tester.pumpAndSettle();
    expect(api.calls('PUT', '/courses/c1/meetings'), isEmpty);
    expect(find.byKey(const ValueKey('meeting-error-0')), findsNothing);
    expect(find.descendant(of: find.byKey(const ValueKey('meeting-row-1')), matching: find.text('與同一天的其他時段重疊')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('meeting-row-2')), matching: find.text('節次超出本課程的節次表')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('meeting-row-2')), matching: find.text('第16節')), findsOneWidget);
    // Editing clears the messages.
    await tester.tap(find.byKey(const ValueKey('meeting-remove-1')));
    await tester.pumpAndSettle();
    expect(find.text('與同一天的其他時段重疊'), findsNothing);
  });

  testWidgets('server field errors land next to the right row and field', (tester) async {
    final api = await settingsApi(
      [meetingJson('a', 1, 2, 3, location: 'R1'), meetingJson('b', 3, 2, 3)],
      extra: {
        'PUT /courses/c1/meetings': (o) async => FakeResponse.error(
          400,
          'common.errValidation',
          extra: {
            'fields': {
              'meetings.0.location': 'courses.validation.meetingLocationTooLong',
              'meetings.1.period_to': 'courses.validation.meetingPeriodRange',
            },
          },
        ),
      },
    );
    await bootApp(tester, api, location: '/courses/c1/settings', size: tall);
    await tester.tap(find.byKey(const ValueKey('meetings-save')));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const ValueKey('meeting-row-0')), matching: find.text('地點最多 50 字')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('meeting-row-1')), matching: find.text('節次超出本課程的節次表')), findsOneWidget);
    expect(find.byKey(const ValueKey('error-banner')), findsNothing);
  });

  testWidgets('at the maximum the add button is disabled and says why', (tester) async {
    final full = [for (var i = 0; i < 14; i++) meetingJson('m$i', i % 7, i < 7 ? 0 : 2, i < 7 ? 1 : 3)];
    final api = await settingsApi(full);
    await bootApp(tester, api, location: '/courses/c1/settings', size: tall);
    expect(tester.widget<UButton>(find.byKey(const ValueKey('meeting-add'))).onPressed, isNull);
    expect(find.text('最多 14 個時段'), findsOneWidget);
  });

  testWidgets('students see the meeting times read-only from the course app bar', (tester) async {
    final api = await signedInApi({
      ...courseRoutes(),
      'GET /courses/c1': (o) async => json({
        ...courseDetail(role: 'student'),
        'meetings': [meetingJson('m1', 2, 2, 3, location: 'R101'), meetingJson('m2', 4, 5, 6)],
      }),
    }, me: meJson(role: 'student'));
    await bootApp(tester, api, location: '/courses/c1/announcements');
    await tester.tap(find.byKey(const ValueKey('course-meetings')));
    await tester.pumpAndSettle();
    expect(find.text('週二 第3–4節（10:20–12:10）'), findsOneWidget);
    expect(find.text('R101'), findsOneWidget);
    expect(find.text('週四 第6–7節（13:20–15:10）'), findsOneWidget);
    expect(find.byKey(const ValueKey('meeting-add')), findsNothing);
  });

  testWidgets('no meeting times: no button in the course app bar', (tester) async {
    final api = await signedInApi(courseRoutes());
    await bootApp(tester, api, location: '/courses/c1/announcements');
    expect(find.byKey(const ValueKey('course-meetings')), findsNothing);
  });

  testWidgets('course set-up: class times added but not saved go in with "done"', (tester) async {
    Map<String, dynamic>? sent;
    final api = await settingsApi(
      const [],
      extra: {
        'PUT /courses/c1/meetings': (o) async {
          sent = bodyOf(o);
          return json({'periods': periodTable(), 'meetings': <Object>[]});
        },
      },
    );
    await bootApp(tester, api, location: '/courses/c1/setup', size: tall);
    await tester.tap(find.byKey(const ValueKey('meeting-add')));
    await tester.pumpAndSettle();
    if (tall.width > 600) expect(tester.getSize(find.byKey(const ValueKey('setup-done'))).width, UWidePrimary.maxWidth);
    await tester.tap(find.byKey(const ValueKey('setup-done')));
    await pumpFrames(tester);
    expect(sent!['meetings'], hasLength(1));
    expect(find.byKey(const ValueKey('course-setup')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
