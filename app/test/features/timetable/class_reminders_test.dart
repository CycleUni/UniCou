import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_10y.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import 'package:unicou_app/core/auth/session.dart';
import 'package:unicou_app/core/l10n/locale.dart';
import 'package:unicou_app/core/notifications/local_notifier.dart';
import 'package:unicou_app/core/notifications/plugin_local_notifier.dart';
import 'package:unicou_app/core/time/course_zone.dart';
import 'package:unicou_app/features/courses/course_models.dart';
import 'package:unicou_app/features/timetable/class_reminders.dart';
import 'package:unicou_app/features/timetable/personal_timetable.dart';
import 'package:unicou_app/features/timetable/timetable_page.dart';
import 'package:unicou_app/l10n/gen/app_localizations.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../../helpers/fake_local_notifier.dart';
import 'timetable_test.dart' show withMeetings;

/// Monday 2026-11-23 10:30 in Asia/Taipei.
final _now = DateTime.utc(2026, 11, 23, 2, 30).millisecondsSinceEpoch;

final zh = lookupAppLocalizations(const Locale('zh', 'TW'));

// Built-in periods: index 0 = 08:10, 2 = 10:20, 5 = 13:20.
final calculus = withMeetings(courseSummary('c1', '微積分'), [meetingJson('m1', 1, 2, 3, location: 'R101'), meetingJson('m2', 3, 5, 6)]);
final algebra = withMeetings(courseSummary('c2', '線性代數', role: 'student'), [meetingJson('m3', 1, 0, 1)]);

Future<ProviderContainer> boot(
  WidgetTester tester,
  FakeLocalNotifier local, {
  ClassReminderSettings? saved,
  String? location,
  Routes extra = const {},
}) async {
  final api = await signedInApi({
    ...courseRoutes(list: [calculus, algebra]),
    ...extra,
  });
  return bootApp(
    tester,
    api,
    location: location,
    extra: [localNotifierProvider.overrideWithValue(local), classReminderStoreProvider.overrideWithValue(MemoryClassReminderStore(saved))],
  );
}

void main() {
  group('planClassReminders', () {
    List<TimetableEntry> entries([List<PersonalEntry> personal = const []]) =>
        timetableEntries([CourseSummary.fromJson(calculus), CourseSummary.fromJson(algebra)], personal);

    test('one weekly reminder per meeting, lead minutes before the start, sorted, with the room', () {
      final plan = planClassReminders(entries(), 10, zh, _now);
      expect(
        [for (final n in plan) (n.weekday, n.minuteOfDay, n.title)],
        [(1, 8 * 60, '線性代數'), (1, 10 * 60 + 10, '微積分'), (3, 13 * 60 + 10, '微積分')],
      );
      expect(plan.map((n) => n.id), [reminderIdBase, reminderIdBase + 1, reminderIdBase + 2]);
      expect(plan[0].body, '10 分鐘後上課（08:10）');
      expect(plan[1].body, '10 分鐘後上課（10:20，R101）');
      expect(plan[1].route, '/courses/c1');
    });

    test('a reminder before midnight moves to the previous day; no start time, no reminder; hand-added open the timetable', () {
      final early = PersonalEntry(
        title: '晨練',
        meeting: const CourseMeeting(id: 'p1', weekday: 0, periodFrom: 0, periodTo: 0, startTime: '00:10', endTime: '01:00'),
      );
      const blank = PersonalEntry(
        title: '無時間',
        meeting: CourseMeeting(id: 'p2', weekday: 2, periodFrom: 0, periodTo: 0),
      );
      final plan = planClassReminders(entries([early, blank]), 30, zh, _now);
      final morning = plan.firstWhere((n) => n.title == '晨練');
      expect((morning.weekday, morning.minuteOfDay), (6, 23 * 60 + 40));
      expect(morning.route, '/timetable');
      expect(plan.where((n) => n.title == '無時間'), isEmpty);
    });

    test('a course repeats on its own clock, a hand-added class on the device clock; the words say the device time', () {
      final before = deviceUtcOffset;
      addTearDown(() => deviceUtcOffset = before);
      final jp = CourseSummary.fromJson({...calculus, 'id': 'jp', 'region': 'jp'});
      final mine = PersonalEntry(
        title: '晨練',
        meeting: const CourseMeeting(id: 'p1', weekday: 1, periodFrom: 0, periodTo: 0, startTime: '07:00', endTime: '08:00'),
      );
      final here = planClassReminders(timetableEntries([jp], [mine]), 10, zh, _now);
      expect(
        [for (final n in here) (n.timeZone, n.weekday, n.minuteOfDay)],
        [('Asia/Taipei', 1, 6 * 60 + 50), ('Asia/Tokyo', 1, 10 * 60 + 10), ('Asia/Tokyo', 3, 13 * 60 + 10)],
      );
      expect(here[1].body, '10 分鐘後上課（09:20，R101）');
      // New York in winter: Monday's class in Tokyo is on Sunday evening; 07:00 there is 12:00 UTC.
      deviceUtcOffset = (_) => const Duration(hours: -5);
      final there = planClassReminders(timetableEntries([jp], [mine]), 10, zh, _now);
      expect(
        [for (final n in there) (n.timeZone, n.weekday, n.minuteOfDay)],
        [('Asia/Tokyo', 1, 10 * 60 + 10), ('UTC', 1, 11 * 60 + 50), ('Asia/Tokyo', 3, 13 * 60 + 10)],
      );
      expect(there[0].body, '10 分鐘後上課（20:20，R101）');
      expect(there[1].body, '10 分鐘後上課（07:00）');
    });

    test('at most reminderMax reminders (iOS keeps 64 pending)', () {
      final many = [
        for (var i = 0; i < 80; i++)
          PersonalEntry(
            title: 'c$i',
            meeting: CourseMeeting(
              id: 'p$i',
              weekday: i % 7,
              periodFrom: 0,
              periodTo: 0,
              startTime: '${(8 + i ~/ 7).toString().padLeft(2, '0')}:00',
              endTime: '23:00',
            ),
          ),
      ];
      expect(planClassReminders(timetableEntries(const [], many), 5, zh, _now), hasLength(reminderMax));
    });

    test('settings: off and 10 minutes by default; unknown leads fall back', () {
      expect(ClassReminderSettings.defaults, const ClassReminderSettings(enabled: false, leadMinutes: 10));
      expect(ClassReminderSettings.fromJson({'enabled': true, 'lead': 7}), const ClassReminderSettings(enabled: true));
      expect(ClassReminderSettings.fromJson('x'), ClassReminderSettings.defaults);
      expect(reminderRoute('/courses/c1'), '/courses/c1');
      expect(reminderRoute('/timetable'), '/timetable');
      expect(reminderRoute('/admin'), isNull);
      expect(reminderRoute('/courses/../admin'), isNull);
    });
  });

  test('nextWeekly: the next weekday + time in Asia/Taipei, strictly in the future', () {
    tzdata.initializeTimeZones();
    final taipei = tz.getLocation('Asia/Taipei');
    final monday10 = tz.TZDateTime(taipei, 2026, 11, 23, 10); // Monday
    expect(nextWeekly(monday10, 1, 10 * 60 + 10), tz.TZDateTime(taipei, 2026, 11, 23, 10, 10));
    expect(nextWeekly(monday10, 1, 10 * 60), tz.TZDateTime(taipei, 2026, 11, 30, 10));
    expect(nextWeekly(monday10, 0, 8 * 60), tz.TZDateTime(taipei, 2026, 11, 29, 8));
    expect(nextWeekly(monday10, 3, 13 * 60), tz.TZDateTime(taipei, 2026, 11, 25, 13));
    // The clock changes on Sunday 2027-03-14 and 2027-11-07 in New York: the hour stays.
    final ny = tz.getLocation('America/New_York');
    expect(nextWeekly(tz.TZDateTime(ny, 2027, 3, 13, 12), 1, 10 * 60), tz.TZDateTime(ny, 2027, 3, 15, 10));
    expect(nextWeekly(tz.TZDateTime(ny, 2027, 11, 6, 12), 6, 10 * 60), tz.TZDateTime(ny, 2027, 11, 13, 10));
  });

  group('scheduling', () {
    testWidgets('back in the app in another zone: hand-added classes are planned again', (tester) async {
      final before = deviceUtcOffset;
      addTearDown(() => deviceUtcOffset = before);
      final local = FakeLocalNotifier();
      final mine = {...meetingJson('p1', 1, 0, 0), 'title': '晨練'};
      await boot(
        tester,
        local,
        saved: const ClassReminderSettings(enabled: true),
        extra: {
          'GET /me/timetable': (o) async => json({
            'periods': periodTable(),
            'entries': [mine],
          }),
        },
      );
      WeeklyNotification morning() => local.scheduled.values.firstWhere((n) => n.title == '晨練');
      expect(morning().timeZone, 'Asia/Taipei');
      deviceUtcOffset = (_) => const Duration(hours: -5);
      for (final s in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
      await tester.pumpAndSettle();
      expect((morning().timeZone, morning().weekday, morning().minuteOfDay), ('UTC', 1, 13 * 60)); // 08:10 − 10 min, five hours behind UTC
    });

    testWidgets('off by default: nothing is scheduled', (tester) async {
      final local = FakeLocalNotifier();
      await boot(tester, local);
      expect(local.scheduled, isEmpty);
    });

    testWidgets('on: the week is scheduled; a new lead reschedules; signing out cancels everything', (tester) async {
      final local = FakeLocalNotifier()
        ..scheduled[reminderIdBase + 40] = const WeeklyNotification(
          id: reminderIdBase + 40,
          weekday: 1,
          minuteOfDay: 1,
          title: 'old',
          body: '',
          route: '/timetable',
        )
        ..scheduled[5] = const WeeklyNotification(id: 5, weekday: 1, minuteOfDay: 1, title: 'not ours', body: '', route: '/timetable');
      final c = await boot(tester, local, saved: const ClassReminderSettings(enabled: true, leadMinutes: 15));
      await tester.pumpAndSettle();
      expect(
        [for (final n in local.sorted) (n.id, n.title, n.minuteOfDay)],
        [
          (5, 'not ours', 1), // other notifications are left alone
          (reminderIdBase, '線性代數', 7 * 60 + 55),
          (reminderIdBase + 1, '微積分', 10 * 60 + 5),
          (reminderIdBase + 2, '微積分', 13 * 60 + 5),
        ],
      );
      expect(local.channels, {'上課提醒'});

      await c.read(classReminderSettingsProvider.notifier).set(const ClassReminderSettings(enabled: true, leadMinutes: 5));
      await tester.pumpAndSettle();
      expect(local.scheduled[reminderIdBase]?.minuteOfDay, 8 * 60 + 5);

      final done = c.read(sessionProvider).logout();
      await tester.pumpAndSettle();
      await done;
      await tester.pumpAndSettle();
      expect(local.scheduled.keys, [5]);
    });

    testWidgets('cold start offline: the reminders already on the device are kept', (tester) async {
      const kept = WeeklyNotification(id: reminderIdBase, weekday: 1, minuteOfDay: 480, title: '線性代數', body: '', route: '/courses/c2');
      final local = FakeLocalNotifier()..scheduled[reminderIdBase] = kept;
      final api = await signedInApi({
        'GET /courses': (o) async => json({'code': 'common.errInternal'}, 500),
      });
      await bootApp(
        tester,
        api,
        extra: [
          localNotifierProvider.overrideWithValue(local),
          classReminderStoreProvider.overrideWithValue(MemoryClassReminderStore(const ClassReminderSettings(enabled: true))),
        ],
      );
      await tester.pumpAndSettle();
      expect(local.scheduled.values, [kept]);
    });

    testWidgets('cold start signed out: leftover reminders are cancelled', (tester) async {
      const left = WeeklyNotification(id: reminderIdBase, weekday: 1, minuteOfDay: 480, title: 'x', body: '', route: '/timetable');
      final local = FakeLocalNotifier()..scheduled[reminderIdBase] = left;
      await bootApp(
        tester,
        FakeApi({}),
        extra: [
          localNotifierProvider.overrideWithValue(local),
          classReminderStoreProvider.overrideWithValue(MemoryClassReminderStore(const ClassReminderSettings(enabled: true))),
        ],
      );
      await tester.pumpAndSettle();
      expect(local.scheduled, isEmpty);
    });

    testWidgets('updated while signed out: the old per-device setting is dropped, not handed to the next account', (tester) async {
      final store = MemoryClassReminderStore(const ClassReminderSettings(enabled: true, leadMinutes: 15));
      await bootApp(
        tester,
        FakeApi({}),
        extra: [localNotifierProvider.overrideWithValue(FakeLocalNotifier()), classReminderStoreProvider.overrideWithValue(store)],
      );
      await tester.pumpAndSettle();
      expect(store.legacy, isNull);
      expect(await store.load('someone-else'), isNull);
    });

    testWidgets('a reminder that launched the app opens its page once the session is restored', (tester) async {
      final local = FakeLocalNotifier(launch: '/timetable');
      final c = await boot(tester, local, saved: const ClassReminderSettings(enabled: true));
      await tester.pumpAndSettle();
      expect(currentPath(c), '/timetable');
    });

    testWidgets('another account signing in on the device gets its own courses, not the last one\'s', (tester) async {
      final local = FakeLocalNotifier();
      final store = MemoryClassReminderStore(null, {
        'u1': const ClassReminderSettings(enabled: true),
        'u2': const ClassReminderSettings(enabled: true),
      });
      var who = 'u1';
      final api = await signedInApi({
        'GET /me': (o) async => json(meJson(id: who)),
        'GET /courses': (o) async => json({
          'results': who == 'u1' ? [calculus] : [algebra],
        }),
        'POST /auth/logout': (o) async => const FakeResponse(204, null),
      });
      final c = await bootApp(
        tester,
        api,
        extra: [localNotifierProvider.overrideWithValue(local), classReminderStoreProvider.overrideWithValue(store)],
      );
      await tester.pumpAndSettle();
      expect(local.sorted.map((n) => n.title).toSet(), {'微積分'});
      final done = c.read(sessionProvider).logout();
      await tester.pumpAndSettle();
      await done;
      expect(local.scheduled, isEmpty);
      who = 'u2';
      await api.store.save(const SessionTokens(accessToken: 'at2', refreshToken: 'rt2'));
      final back = c.read(sessionProvider).bootstrap();
      await tester.pumpAndSettle();
      await back;
      await tester.pumpAndSettle();
      expect(local.sorted.map((n) => n.title).toSet(), {'線性代數'});
    });

    testWidgets('settings are per account: B does not inherit A\'s; signing out keeps A\'s for A', (tester) async {
      final local = FakeLocalNotifier();
      var who = 'u1';
      // The per-device setting of earlier versions goes to the account signed in at the update (u1).
      final store = MemoryClassReminderStore(const ClassReminderSettings(enabled: true, leadMinutes: 15));
      final api = await signedInApi({
        'GET /me': (o) async => json(meJson(id: who)),
        ...courseRoutes(list: [calculus, algebra]),
        'POST /auth/logout': (o) async => const FakeResponse(204, null),
      });
      final c = await bootApp(
        tester,
        api,
        extra: [localNotifierProvider.overrideWithValue(local), classReminderStoreProvider.overrideWithValue(store)],
      );
      await tester.pumpAndSettle();
      expect(c.read(classReminderSettingsProvider), const ClassReminderSettings(enabled: true, leadMinutes: 15));
      expect(local.scheduled, hasLength(3));
      expect(store.legacy, isNull);
      expect(store.byUser, {'u1': const ClassReminderSettings(enabled: true, leadMinutes: 15)});

      final done = c.read(sessionProvider).logout();
      await tester.pumpAndSettle();
      await done;
      expect(local.scheduled, isEmpty);
      expect(c.read(classReminderSettingsProvider), ClassReminderSettings.defaults);
      expect(store.byUser['u1'], const ClassReminderSettings(enabled: true, leadMinutes: 15));

      who = 'u2';
      await api.store.save(const SessionTokens(accessToken: 'at2', refreshToken: 'rt2'));
      final back = c.read(sessionProvider).bootstrap();
      await tester.pumpAndSettle();
      await back;
      await tester.pumpAndSettle();
      expect(c.read(classReminderSettingsProvider), ClassReminderSettings.defaults);
      expect(local.scheduled, isEmpty);
      await c.read(classReminderSettingsProvider.notifier).set(const ClassReminderSettings(enabled: true, leadMinutes: 5));
      await tester.pumpAndSettle();
      expect(store.byUser, {
        'u1': const ClassReminderSettings(enabled: true, leadMinutes: 15),
        'u2': const ClassReminderSettings(enabled: true, leadMinutes: 5),
      });
    });

    testWidgets('the Android channels are created at start-up, named in the app language', (tester) async {
      final local = FakeLocalNotifier();
      await boot(tester, local);
      await tester.pumpAndSettle();
      expect(local.created, {
        courseUpdatesChannelId: const NotificationChannelSpec(id: 'course_updates', name: '課程通知', description: '公告、題目開放作答等課程消息'),
        classReminderChannelId: const NotificationChannelSpec(id: 'class_reminders', name: '上課提醒', description: '每堂課開始前的提醒'),
      });
    });

    testWidgets('phone App: a new system language renames the channels and rewrites the scheduled reminders', (tester) async {
      systemLanguageOnly = true;
      tester.platformDispatcher.localesTestValue = const [Locale('zh', 'TW')];
      addTearDown(() {
        systemLanguageOnly = false;
        tester.platformDispatcher.clearLocalesTestValue();
      });
      final local = FakeLocalNotifier();
      await boot(tester, local, saved: const ClassReminderSettings(enabled: true));
      await tester.pumpAndSettle();
      final en = lookupAppLocalizations(const Locale('en'));
      expect(local.created[classReminderChannelId]?.name, zh.reminderChannelName);
      final before = local.scheduled[reminderIdBase]!.body;
      tester.platformDispatcher.localesTestValue = const [Locale('en', 'US')];
      await tester.pumpAndSettle();
      expect(local.created[classReminderChannelId]?.name, en.reminderChannelName);
      expect(local.channels, contains(en.reminderChannelName));
      expect(local.scheduled[reminderIdBase]!.body, isNot(before));
    });

    testWidgets('tapping a reminder opens its page; other routes are ignored', (tester) async {
      final local = FakeLocalNotifier();
      final c = await boot(tester, local, saved: const ClassReminderSettings(enabled: true));
      local.taps.add('/admin/users');
      await tester.pumpAndSettle();
      expect(currentPath(c), '/home');
      local.taps.add('/timetable');
      await tester.pumpAndSettle();
      expect(currentPath(c), '/timetable');
    });
  });

  group('settings', () {
    testWidgets('turning reminders on asks for permission and picks a lead time', (tester) async {
      final local = FakeLocalNotifier();
      final c = await boot(tester, local, location: '/me/notifications');
      final toggle = find.byKey(const ValueKey('reminder-enabled'));
      await tester.scrollUntilVisible(toggle, 200, scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      expect(find.text('上課前提醒'), findsOneWidget);
      expect(tester.widget<USwitchRow>(toggle).value, isFalse);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(local.permissionRequests, 1);
      expect(c.read(classReminderSettingsProvider), const ClassReminderSettings(enabled: true, leadMinutes: 10));
      expect(local.scheduled, hasLength(3));

      await tester.tap(find.byKey(const ValueKey('reminder-lead-30')));
      await tester.pumpAndSettle();
      expect(c.read(classReminderSettingsProvider).leadMinutes, 30);
      expect(local.scheduled[reminderIdBase]?.minuteOfDay, 7 * 60 + 40);
    });

    testWidgets('permission refused: stays off and explains', (tester) async {
      final local = FakeLocalNotifier(allow: false);
      final c = await boot(tester, local, location: '/me/notifications');
      final toggle = find.byKey(const ValueKey('reminder-enabled'));
      await tester.scrollUntilVisible(toggle, 200, scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(c.read(classReminderSettingsProvider).enabled, isFalse);
      expect(find.text('沒有通知權限，請到系統設定允許 UniCou 傳送通知'), findsOneWidget);
      expect(local.scheduled, isEmpty);
    });

    testWidgets('notifications turned off in the system settings: a note and a way there; gone once allowed again', (tester) async {
      final local = FakeLocalNotifier(enabled: false);
      await boot(tester, local, location: '/me/notifications', saved: const ClassReminderSettings(enabled: true));
      final note = find.byKey(const ValueKey('notify-permission-off'));
      await tester.scrollUntilVisible(note, 200, scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      expect(find.text('UniCou 通知已於系統設定中關閉，即使開啟此處開關也無法接收通知。'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('notify-open-settings')));
      await tester.pumpAndSettle();
      expect(local.settingsOpened, 1);

      // Back from the system settings with notifications allowed: checked again on resume.
      local.enabled = true;
      for (final st in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
        tester.binding.handleAppLifecycleStateChanged(st);
      }
      for (final st in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
        tester.binding.handleAppLifecycleStateChanged(st);
      }
      await tester.pumpAndSettle();
      expect(note, findsNothing);
    });

    testWidgets('notifications off but nothing here is on: no note', (tester) async {
      final local = FakeLocalNotifier(enabled: false);
      await boot(tester, local, location: '/me/notifications');
      final toggle = find.byKey(const ValueKey('reminder-enabled'));
      await tester.scrollUntilVisible(toggle, 200, scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('notify-permission-off')), findsNothing);
    });

    testWidgets('no local notifications (web): the section explains instead of offering the switch', (tester) async {
      final api = await signedInApi(courseRoutes());
      await bootApp(tester, api, location: '/me/notifications');
      final note = find.byKey(const ValueKey('reminder-unsupported'));
      await tester.scrollUntilVisible(note, 200, scrollable: find.byType(Scrollable).first);
      expect(note, findsOneWidget);
      expect(find.byKey(const ValueKey('reminder-enabled')), findsNothing);
    });
  });

  group('SharedPrefsClassReminderStore', () {
    test('per account; the per-device setting of earlier versions moves to the first account that reads', () async {
      SharedPreferences.setMockInitialValues({'uc_class_reminders': '{"enabled":true,"lead":30}'});
      final store = SharedPrefsClassReminderStore();
      expect(await store.load('u1'), const ClassReminderSettings(enabled: true, leadMinutes: 30));
      expect(await store.load('u2'), isNull);
      await store.save('u2', const ClassReminderSettings(enabled: true, leadMinutes: 5));
      expect(await store.load('u1'), const ClassReminderSettings(enabled: true, leadMinutes: 30));
      expect(await store.load('u2'), const ClassReminderSettings(enabled: true, leadMinutes: 5));
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('uc_class_reminders'), isNull);
      expect(prefs.getKeys(), {'uc.v1.u.u1.class_reminders', 'uc.v1.u.u2.class_reminders'});
    });
  });
}
