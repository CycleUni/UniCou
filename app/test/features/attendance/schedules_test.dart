import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/time/clock.dart';
import 'package:unicou_app/features/attendance/attendance_labels.dart';
import 'package:unicou_app/features/attendance/create_schedule_dialog.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/attendance_fixtures.dart';
import '../../helpers/fake_api.dart';

const _wide = Size(1280, 900);

Future<FakeApi> staffApi(List<Map<String, dynamic>> schedules, [Routes extra = const {}]) => signedInApi({
  ...attendanceRoutes(),
  'GET /courses/c1/attendance-schedules': (o) async => json({'results': schedules}),
  ...extra,
});

/// Leaves exactly [day] (0 = Sunday) selected, whatever weekday the dialog started with.
Future<void> onlyWeekday(WidgetTester tester, int day) async {
  final today = taipeiTime(DateTime.now().millisecondsSinceEpoch).weekday % 7;
  if (today != day) {
    await tester.tap(find.byKey(ValueKey('weekday-$today')));
    await tester.pump();
    await tester.tap(find.byKey(ValueKey('weekday-$day')));
  }
  await tester.pumpAndSettle();
}

void main() {
  test('countScheduleDates counts matching days inclusively', () {
    // 2026-11-02 is a Monday; four Mondays and four Wednesdays up to 2026-11-25.
    expect(countScheduleDates(DateTime(2026, 11, 2), DateTime(2026, 11, 25), {1, 3}), 8);
    expect(countScheduleDates(DateTime(2026, 11, 2), DateTime(2026, 11, 2), {1}), 1);
    expect(countScheduleDates(DateTime(2026, 11, 3), DateTime(2026, 11, 8), {1}), 0);
    // Today's time has passed: the server makes no sheet for it.
    final now = DateTime(2026, 11, 2, 9, 44);
    expect(countScheduleDates(now, DateTime(2026, 11, 25), {1, 3}, at: const TimeOfDay(hour: 8, minute: 10), now: now), 7);
    expect(countScheduleDates(now, DateTime(2026, 11, 25), {1, 3}, at: const TimeOfDay(hour: 10, minute: 0), now: now), 8);
  });

  testWidgets('console → schedules: list shows the pattern, window and counts', (tester) async {
    final next = DateTime.utc(2026, 12, 1, 0, 10).millisecondsSinceEpoch;
    final api = await staffApi([
      scheduleJson(weekdays: [2, 4], nextOpenAt: next),
    ]);
    await bootApp(tester, api, location: '/courses/c1/attendance', size: _wide);
    await connectLive(tester, api);
    await tester.tap(find.byKey(const ValueKey('attendance-schedules')));
    await tester.pumpAndSettle();
    expect(find.text('排程點名'), findsWidgets);
    expect(find.text('每週二, 四 08:10'), findsOneWidget);
    expect(find.text('2026-09-01 – 2027-01-10 · 快速點名'), findsOneWidget);
    expect(find.text('準時 3 分鐘、遲到 5 分鐘'), findsOneWidget);
    expect(find.text('待開放 10 · 已開放 2 · 已取消 0'), findsOneWidget);
    expect(find.text('下次開放 ${dateTime(next)}'), findsOneWidget);
  });

  testWidgets('empty list', (tester) async {
    final api = await staffApi([]);
    await bootApp(tester, api, location: '/courses/c1/attendance/schedules', size: _wide);
    expect(find.byKey(const ValueKey('schedules-empty')), findsOneWidget);
  });

  testWidgets('create quick: weekdays, time and window are sent; the count is announced', (tester) async {
    Map<String, dynamic>? body;
    var list = <Map<String, dynamic>>[];
    final api = await staffApi([], {
      'POST /courses/c1/attendance-schedules': (o) async {
        body = bodyOf(o);
        list = [
          scheduleJson(weekdays: [2], scheduled: 18, started: 0),
        ];
        return json({
          ...list.single,
          'created_sessions': [
            for (var i = 0; i < 18; i++) {'id': 's$i', 'title': 't', 'scheduled_open_at': 0},
          ],
        }, 201);
      },
    });
    api.routes['GET /courses/c1/attendance-schedules'] = (o) async => json({'results': list});
    await bootApp(tester, api, location: '/courses/c1/attendance/schedules', size: _wide);
    await tester.tap(find.byKey(const ValueKey('schedules-empty-new')));
    await tester.pumpAndSettle();

    // No day picked: the preview explains and the button is disabled.
    final today = taipeiTime(DateTime.now().millisecondsSinceEpoch).weekday % 7;
    await tester.tap(find.byKey(ValueKey('weekday-$today')));
    await tester.pumpAndSettle();
    expect(find.text('日期範圍內無符合所選星期的日期。請調整日期範圍或星期。'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('create-schedule')));
    await tester.pumpAndSettle();
    expect(body, isNull);

    await tester.tap(find.byKey(const ValueKey('weekday-2')));
    await tester.pumpAndSettle();
    // On a Tuesday after the class time (08:10) today's class has passed, so the window holds one fewer.
    final wall = taipeiTime(DateTime.now().millisecondsSinceEpoch);
    final todayMissed = wall.weekday % 7 == 2 && wall.hour * 60 + wall.minute >= 8 * 60 + 10;
    expect(find.text('將建立 ${todayMissed ? 17 : 18} 張點名單'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('schedule-late-min')), '10');
    await tester.tap(find.byKey(const ValueKey('create-schedule')));
    await tester.pumpAndSettle();

    final now = taipeiTime(DateTime.now().millisecondsSinceEpoch);
    final start = DateTime(now.year, now.month, now.day);
    expect(body, {
      'mode': 'quick',
      'start_date': isoDate(start),
      'end_date': isoDate(DateTime(start.year, start.month, start.day + 7 * 18 - 1)),
      'weekdays': [2],
      'time_of_day': '08:10',
      'timezone': 'Asia/Taipei',
      'on_time_min': 3,
      'late_min': 10,
      'record_late': true,
      'code_required': false,
      'show_on_home': true,
      'auto_open': false, // opt-in: off unless the teacher turns it on
    });
    expect(find.text('已建立 18 張排程點名單'), findsOneWidget);
    expect(find.byKey(const ValueKey('schedule-sc1')), findsOneWidget);
  });

  testWidgets('create with "auto-open at the scheduled time" turned on sends auto_open', (tester) async {
    Map<String, dynamic>? body;
    final api = await staffApi([], {
      'POST /courses/c1/attendance-schedules': (o) async {
        body = bodyOf(o);
        return json({...scheduleJson(), 'created_sessions': <Object>[]}, 201);
      },
    });
    await bootApp(tester, api, location: '/courses/c1/attendance/schedules', size: _wide);
    await tester.tap(find.byKey(const ValueKey('schedules-empty-new')));
    await tester.pumpAndSettle();
    final autoOpen = find.byKey(const ValueKey('schedule-auto-open'));
    await tester.ensureVisible(autoOpen);
    await tester.pumpAndSettle();
    expect(tester.widget<USwitchRow>(autoOpen).value, isFalse);
    await tester.tap(autoOpen);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('create-schedule')));
    await tester.pumpAndSettle();
    expect(body!['auto_open'], isTrue);
  });

  testWidgets('the card switch turns auto-open on; an off schedule shows no next open time', (tester) async {
    final next = DateTime.utc(2026, 12, 1, 0, 10).millisecondsSinceEpoch;
    var list = [scheduleJson(nextOpenAt: next, autoOpen: false)];
    Map<String, dynamic>? body;
    final api = await staffApi([], {
      'PATCH /attendance-schedules/sc1': (o) async {
        body = bodyOf(o);
        list = [scheduleJson(nextOpenAt: next)];
        return json(list.single);
      },
    });
    api.routes['GET /courses/c1/attendance-schedules'] = (o) async => json({'results': list});
    await bootApp(tester, api, location: '/courses/c1/attendance/schedules', size: _wide);
    final toggle = find.byKey(const ValueKey('auto-open-sc1'));
    expect(tester.widget<USwitchRow>(toggle).value, isFalse);
    expect(find.text('下次開放 ${dateTime(next)}'), findsNothing);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(body, {'auto_open': true});
    expect(tester.widget<USwitchRow>(toggle).value, isTrue);
    expect(find.text('下次開放 ${dateTime(next)}'), findsOneWidget);
  });

  testWidgets('every day for a semester is over the 120-sheet limit', (tester) async {
    final api = await staffApi([]);
    await bootApp(tester, api, location: '/courses/c1/attendance/schedules', size: _wide);
    await tester.tap(find.byKey(const ValueKey('schedules-empty-new')));
    await tester.pumpAndSettle();
    final today = taipeiTime(DateTime.now().millisecondsSinceEpoch).weekday % 7;
    for (final d in weekdayOrder) {
      if (d != today) {
        await tester.tap(find.byKey(ValueKey('weekday-$d')));
        await tester.pump();
      }
    }
    await tester.pumpAndSettle();
    expect(find.text('一次最多 120 張，請縮短日期範圍或減少星期'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('create-schedule')));
    await tester.pumpAndSettle();
    expect(api.calls('POST', '/courses/c1/attendance-schedules'), isEmpty);
  });

  testWidgets('create GPS: the teacher position is the centre, with the radius', (tester) async {
    Map<String, dynamic>? body;
    final api = await staffApi([], {
      'POST /courses/c1/attendance-schedules': (o) async {
        body = bodyOf(o);
        return json({...scheduleJson(mode: 'gps'), 'created_sessions': <Object>[]}, 201);
      },
    });
    await bootApp(tester, api, location: '/courses/c1/attendance/schedules', size: _wide);
    await tester.tap(find.byKey(const ValueKey('schedules-empty-new')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('GPS 點名'));
    await tester.pumpAndSettle();
    expect(find.text('將以你目前的位置作為每次點名的中心點，請於上課地點建立。'), findsOneWidget);
    await onlyWeekday(tester, 3);
    // "Show on student home" is on by default; unticked, every sheet of the schedule stays off students' Home page.
    final showOnHome = find.byKey(const ValueKey('show-on-home'));
    await tester.ensureVisible(showOnHome);
    await tester.pumpAndSettle();
    expect(find.text('關閉後，學生需進入課程才能看到本次點名'), findsOneWidget);
    expect(tester.widget<USwitchRow>(showOnHome).value, isTrue);
    await tester.tap(showOnHome);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('create-schedule')));
    await tester.pumpAndSettle();
    expect(api.location.calls, 1);
    expect(body!['show_on_home'], isFalse);
    expect(body!['mode'], 'gps');
    expect(body!['weekdays'], [3]);
    expect(body!['radius_m'], 100);
    expect(body!['center'], {'lat': 25.0173, 'lng': 121.5398, 'accuracy_m': 12});
  });

  testWidgets('server field error shows next to the field', (tester) async {
    final api = await staffApi([], {
      'POST /courses/c1/attendance-schedules': (o) async => FakeResponse.error(
        400,
        'common.errValidation',
        extra: {
          'fields': {'late_min': 'attendance.validation.windowRange'},
        },
      ),
    });
    await bootApp(tester, api, location: '/courses/c1/attendance/schedules', size: _wide);
    await tester.tap(find.byKey(const ValueKey('schedules-empty-new')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('create-schedule')));
    await tester.pumpAndSettle();
    expect(find.text('時間區間不正確'), findsOneWidget);
  });

  testWidgets('delete asks first, cancels pending sheets and reloads', (tester) async {
    var list = [scheduleJson()];
    final api = await staffApi([], {
      'DELETE /attendance-schedules/sc1': (o) async {
        list = [];
        return json({'cancelled': 3});
      },
      'POST /attendance-schedules/sc1/restore': (o) async {
        list = [scheduleJson()];
        return json({'restored': 3});
      },
    });
    api.routes['GET /courses/c1/attendance-schedules'] = (o) async => json({'results': list});
    await bootApp(tester, api, location: '/courses/c1/attendance/schedules', size: _wide);
    await tester.tap(find.byKey(const ValueKey('delete-schedule-sc1')));
    await tester.pumpAndSettle();
    expect(find.text('尚未開放的點名單將一併取消；已開放或已結束者不受影響。確定要刪除此排程嗎？'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    expect(api.calls('DELETE', '/attendance-schedules/sc1'), hasLength(1));
    expect(find.text('已刪除排程，取消 3 張未開放的點名單'), findsOneWidget);
    expect(find.byKey(const ValueKey('schedules-empty')), findsOneWidget);
    await tester.tap(find.text('復原'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('delete-schedule-sc1')), findsOneWidget);
  });

  testWidgets('history: a scheduled sheet shows when it will open', (tester) async {
    final at = DateTime.utc(2026, 12, 1, 0, 10).millisecondsSinceEpoch;
    final api = await signedInApi(
      attendanceRoutes(
        history: [
          {...sheetJson(id: 'sch', status: 'scheduled', records: null), 'opened_at': null, 'scheduled_open_at': at, 'schedule_id': 'sc1'},
        ],
      ),
    );
    await bootApp(tester, api, location: '/courses/c1/attendance', size: _wide);
    await connectLive(tester, api);
    expect(find.text('預定 ${dateTime(at)} 開放 · 快速點名 · 排程中'), findsOneWidget);
  });

  testWidgets('the sheets still to open are listed under the schedules, not in the history', (tester) async {
    final at = DateTime.utc(2026, 12, 1, 0, 10).millisecondsSinceEpoch;
    final api = await staffApi(
      [scheduleJson()],
      {
        'GET /courses/c1/attendance': (o) async => json({
          'results': [
            if (o.queryParameters['view'] == 'upcoming')
              {...sheetJson(id: 'sch', status: 'scheduled', records: 0), 'opened_at': null, 'scheduled_open_at': at},
          ],
          'next_cursor': null,
        }),
      },
    );
    await bootApp(tester, api, location: '/courses/c1/attendance/schedules', size: _wide);
    expect(find.text('尚未開放的點名單'), findsOneWidget);
    expect(find.text('預定 ${dateTime(at)} 開放 · 快速點名 · 排程中'), findsOneWidget);
    expect(find.text('0 筆'), findsNothing);
  });
}
