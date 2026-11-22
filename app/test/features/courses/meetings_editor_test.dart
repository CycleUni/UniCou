import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/features/courses/course_models.dart';
import 'package:unicou_app/features/courses/meetings_editor.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

const tall = Size(1280, 2400);

Map<String, dynamic> meeting(int weekday, String start, String end, [String? location]) => {
  'id': 'm$weekday$start',
  'weekday': weekday,
  'start_time': start,
  'end_time': end,
  'location': location,
};

CourseMeeting m(int weekday, String start, String end, [String? location]) =>
    CourseMeeting(weekday: weekday, startTime: start, endTime: end, location: location);

Future<FakeApi> settingsApi(List<Map<String, dynamic>> meetings, {Routes extra = const {}}) => signedInApi({
  ...courseRoutes(),
  'GET /courses/c1': (o) async => json({...courseDetail(), 'meetings': meetings}),
  ...extra,
});

Future<void> pickTime(WidgetTester tester, Key button, String hour, String minute) async {
  await tester.tap(find.byKey(button));
  await tester.pumpAndSettle();
  await tester.tap(find.byIcon(Icons.keyboard_outlined));
  await tester.pumpAndSettle();
  final fields = find.descendant(of: find.byType(Dialog), matching: find.byType(TextField));
  await tester.enterText(fields.at(0), hour);
  await tester.enterText(fields.at(1), minute);
  await tester.tap(find.text('確定'));
  await tester.pumpAndSettle();
}

void main() {
  group('validateMeetings (same rules as the backend)', () {
    test('end after start', () {
      expect(validateMeetings([m(1, '10:00', '10:00')], 14), {'meetings.0.end_time': 'courses.validation.meetingEndBeforeStart'});
      expect(validateMeetings([m(1, '10:00', '09:00')], 14), {'meetings.0.end_time': 'courses.validation.meetingEndBeforeStart'});
    });

    test('overlap on the same day is refused, touching is fine, other days do not matter', () {
      expect(validateMeetings([m(1, '10:00', '12:00'), m(1, '12:00', '13:00'), m(2, '10:00', '12:00')], 14), isEmpty);
      expect(validateMeetings([m(1, '10:00', '12:00'), m(1, '11:00', '13:00')], 14), {'meetings.1': 'courses.validation.meetingsOverlap'});
    });

    test('at most the policy maximum; location length', () {
      expect(validateMeetings([for (var h = 8; h < 11; h++) m(1, '$h:00'.padLeft(5, '0'), '$h:30'.padLeft(5, '0'))], 2), {
        'meetings': 'courses.validation.meetingsTooMany',
      });
      expect(validateMeetings([m(1, '10:00', '11:00', 'x' * 51)], 14), {
        'meetings.0.location': 'courses.validation.meetingLocationTooLong',
      });
    });
  });

  testWidgets('edit: existing rows, add one, pick day and times, location → PUT replaces all', (tester) async {
    Map<String, dynamic>? sent;
    final api = await settingsApi(
      [meeting(1, '10:10', '12:00', 'R101')],
      extra: {
        'PUT /courses/c1/meetings': (o) async {
          sent = bodyOf(o);
          return json({'meetings': sent!['meetings']});
        },
      },
    );
    await bootApp(tester, api, location: '/courses/c1/settings', size: tall);
    expect(find.text('上課時間'), findsWidgets);
    expect(find.text('10:10'), findsOneWidget);
    expect(find.text('12:00'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('meeting-add')));
    await tester.pumpAndSettle();
    // A new row continues after the last one: Monday 12:00–13:00.
    expect(find.byKey(const ValueKey('meeting-row-1')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('meeting-weekday-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('週四').last);
    await tester.pumpAndSettle();
    await pickTime(tester, const ValueKey('meeting-start-1'), '14', '20');
    await pickTime(tester, const ValueKey('meeting-end-1'), '16', '10');
    await tester.enterText(find.byKey(const ValueKey('meeting-location-1')), ' 理學院 204 ');

    await tester.tap(find.byKey(const ValueKey('meetings-save')));
    await tester.pumpAndSettle();
    expect(sent, {
      'meetings': [
        {'weekday': 1, 'start_time': '10:10', 'end_time': '12:00', 'location': 'R101'},
        {'weekday': 4, 'start_time': '14:20', 'end_time': '16:10', 'location': '理學院 204'},
      ],
    });
    expect(find.text('已儲存上課時間'), findsOneWidget);
  });

  testWidgets('remove a row; saving an empty list clears the times', (tester) async {
    Map<String, dynamic>? sent;
    final api = await settingsApi(
      [meeting(1, '10:10', '12:00')],
      extra: {
        'PUT /courses/c1/meetings': (o) async {
          sent = bodyOf(o);
          return json({'meetings': <Object>[]});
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

  testWidgets('client checks: end before start and overlap show on their rows and nothing is sent', (tester) async {
    final api = await settingsApi([meeting(1, '10:00', '12:00'), meeting(1, '11:00', '13:00'), meeting(2, '14:00', '13:00')]);
    await bootApp(tester, api, location: '/courses/c1/settings', size: tall);
    await tester.tap(find.byKey(const ValueKey('meetings-save')));
    await tester.pumpAndSettle();
    expect(api.calls('PUT', '/courses/c1/meetings'), isEmpty);
    expect(find.byKey(const ValueKey('meeting-error-0')), findsNothing);
    expect(find.descendant(of: find.byKey(const ValueKey('meeting-row-1')), matching: find.text('與同一天的其他時段重疊')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('meeting-row-2')), matching: find.text('下課時間需晚於上課時間')), findsOneWidget);
    // Editing clears the messages.
    await tester.tap(find.byKey(const ValueKey('meeting-remove-1')));
    await tester.pumpAndSettle();
    expect(find.text('與同一天的其他時段重疊'), findsNothing);
  });

  testWidgets('server field errors land next to the right row and field', (tester) async {
    final api = await settingsApi(
      [meeting(1, '10:00', '12:00', 'R1'), meeting(3, '10:00', '12:00')],
      extra: {
        'PUT /courses/c1/meetings': (o) async => FakeResponse.error(
          400,
          'common.errValidation',
          extra: {
            'fields': {
              'meetings.0.location': 'courses.validation.meetingLocationTooLong',
              'meetings.1': 'courses.validation.meetingsOverlap',
            },
          },
        ),
      },
    );
    await bootApp(tester, api, location: '/courses/c1/settings', size: tall);
    await tester.tap(find.byKey(const ValueKey('meetings-save')));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const ValueKey('meeting-row-0')), matching: find.text('地點最多 50 字')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('meeting-row-1')), matching: find.text('與同一天的其他時段重疊')), findsOneWidget);
    expect(find.byKey(const ValueKey('error-banner')), findsNothing);
  });

  testWidgets('at the maximum the add button is disabled and says why', (tester) async {
    final full = [for (var i = 0; i < 14; i++) meeting(i % 7, i < 7 ? '08:00' : '10:00', i < 7 ? '09:00' : '11:00')];
    final api = await settingsApi(full);
    await bootApp(tester, api, location: '/courses/c1/settings', size: tall);
    expect(tester.widget<TextButton>(find.byKey(const ValueKey('meeting-add'))).onPressed, isNull);
    expect(find.text('最多 14 個時段'), findsOneWidget);
  });

  testWidgets('students see the meeting times read-only from the course app bar', (tester) async {
    final api = await signedInApi({
      ...courseRoutes(),
      'GET /courses/c1': (o) async => json({
        ...courseDetail(role: 'student'),
        'meetings': [meeting(2, '10:10', '12:00', 'R101'), meeting(4, '13:20', '15:10')],
      }),
    }, me: meJson(role: 'student'));
    await bootApp(tester, api, location: '/courses/c1/announcements');
    await tester.tap(find.byKey(const ValueKey('course-meetings')));
    await tester.pumpAndSettle();
    expect(find.text('週二 10:10–12:00'), findsOneWidget);
    expect(find.text('R101'), findsOneWidget);
    expect(find.text('週四 13:20–15:10'), findsOneWidget);
    expect(find.byKey(const ValueKey('meeting-add')), findsNothing);
  });

  testWidgets('no meeting times: no button in the course app bar', (tester) async {
    final api = await signedInApi(courseRoutes());
    await bootApp(tester, api, location: '/courses/c1/announcements');
    expect(find.byKey(const ValueKey('course-meetings')), findsNothing);
  });
}
