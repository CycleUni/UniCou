import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/auth/auth_state.dart';
import 'package:unicou_app/core/time/clock.dart';
import 'package:unicou_app/features/courses/course_models.dart';
import 'package:unicou_app/features/home/home_labels.dart';
import 'package:unicou_app/features/home/home_models.dart';
import 'package:unicou_app/features/home/home_page.dart';
import 'package:unicou_app/features/home/home_repository.dart';
import 'package:unicou_app/l10n/gen/app_localizations_zh.dart';
import 'package:unicou_app/shared/paper/paper.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../../helpers/pump.dart';
import 'home_fixtures.dart';

Future<FakeApi> homeApi(Map<String, dynamic> Function() home, {Map<String, dynamic>? me, Routes extra = const {}}) =>
    signedInApi({...courseRoutes(), 'GET /me/home': (o) async => json(home()), ...extra}, me: me);

/// Boots at [now] with the server agreeing with this device.
Future<ProviderContainer> bootAt(
  WidgetTester tester,
  DateTime now,
  Map<String, dynamic> Function() home, {
  Map<String, dynamic>? me,
  Size size = const Size(390, 844),
}) async {
  final api = await homeApi(home, me: me);
  return bootApp(tester, api, size: size, extra: [clockProvider.overrideWithValue(() => now)]);
}

PaperTagVariant tagVariant(WidgetTester tester, Key key) => tester.widget<PaperTag>(find.byKey(key)).variant;

class _SignedInAs extends AuthController {
  _SignedInAs(this.name);
  final String name;
  @override
  AuthState build() => SignedIn(userId: 'u1', role: GlobalRole.teacher, displayName: name);
}

void main() {
  group('header', () {
    test('greeting by Taipei time of day', () {
      final l = AppLocalizationsZh();
      DateTime at(int h) => DateTime.utc(2026, 11, 23, h);
      expect(homeGreeting(l, at(4)), '晚安');
      expect(homeGreeting(l, at(5)), '早安');
      expect(homeGreeting(l, at(10)), '早安');
      expect(homeGreeting(l, at(11)), '早安');
      expect(homeGreeting(l, at(12)), '午安');
      expect(homeGreeting(l, at(17)), '午安');
      expect(homeGreeting(l, at(18)), '晚安');
      expect(homeGreetingLine(l, at(9), '王老師'), '早安，王老師');
      expect(homeGreetingLine(l, at(9), ' '), '早安');
      expect(homeDateLine(l, at(9)), '11月23日 週一');
    });

    for (final (hour, greeting) in [(9, '早安'), (14, '午安'), (21, '晚安')]) {
      testWidgets('greets with the name at $hour:00 (clock override)', (tester) async {
        final now = taipeiAt(hour, 0);
        await bootAt(tester, now, () => homeJson(serverNow: now.millisecondsSinceEpoch, today: [today('m1', 0, 0, '08:10', '09:00')]));
        expect(find.text('$greeting，王老師'), findsOneWidget);
        expect(find.text('11月23日 週一'), findsOneWidget);
      });
    }

    testWidgets('the date follows the server clock, not a wrong device clock', (tester) async {
      // Device thinks it is Sunday; the server says Monday 10:30 Taipei.
      final device = mondayMorning.subtract(const Duration(days: 1));
      final api = await homeApi(
        () => homeJson(serverNow: mondayMorning.millisecondsSinceEpoch, today: [today('m1', 0, 0, '08:10', '09:00')]),
      );
      await bootApp(tester, api, extra: [clockProvider.overrideWithValue(() => device)]);
      expect(find.text('11月23日 週一'), findsOneWidget);
    });

    test('summary line from the data', () {
      final l = AppLocalizationsZh();
      HomeSummary s(Map<String, dynamic> j) => HomeSummary.fromJson(j, receivedAt: 0);
      expect(homeSummaryLine(l, s(homeJson())), '今天沒有課');
      expect(homeSummaryLine(l, s(busyHome(mondayMorning))), '1 項進行中 · 今天 4 堂課 · 3 項待辦 · 2 則未讀公告');
      expect(
        homeSummaryLine(l, s(homeJson(live: [live('q1', done: true)], todo: [todo('h1')]))),
        '今天沒有課 · 1 項待辦',
        reason: 'items a student already answered are not counted',
      );
      expect(homeSummaryLine(l, s(homeJson(live: [live('q1', role: 'owner', done: true)]))), '1 項進行中 · 今天沒有課');
    });

    testWidgets('shows the summary under the greeting; the page title is announced', (tester) async {
      final handle = tester.ensureSemantics();
      await bootAt(tester, mondayMorning, () => busyHome(mondayMorning));
      expect(find.text('1 項進行中 · 今天 4 堂課 · 3 項待辦 · 2 則未讀公告'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('^首頁')), findsWidgets);
      expect(find.byType(AppBar), findsNothing);
      handle.dispose();
    });
  });

  testWidgets('all clear: one friendly empty state instead of empty sections', (tester) async {
    final api = await homeApi(homeJson);
    final c = await bootApp(tester, api);
    expect(currentPath(c), '/home');
    expect(find.byKey(const ValueKey('home-all-clear')), findsOneWidget);
    expect(find.text('一切就緒'), findsOneWidget);
    expect(find.text('現在進行中'), findsNothing);
    expect(find.byKey(const ValueKey('home-todo')), findsNothing);
    expect(find.byKey(const ValueKey('home-announcements')), findsNothing);
    await tester.tap(find.text('查看課表'));
    await tester.pumpAndSettle();
    expect(currentPath(c), '/timetable');
  });

  testWidgets('only some sections empty: those are hidden, no classes is one short line', (tester) async {
    final api = await homeApi(() => homeJson(announcements: [ann('n1')], unread: 1));
    await bootApp(tester, api);
    expect(find.byKey(const ValueKey('home-all-clear')), findsNothing);
    expect(find.byKey(const ValueKey('home-live')), findsNothing);
    expect(find.byKey(const ValueKey('home-todo')), findsNothing);
    expect(find.byKey(const ValueKey('home-today-empty')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('home-today-empty')), matching: find.text('今天沒有課')), findsOneWidget);
    expect(find.byKey(const ValueKey('home-announcements')), findsOneWidget);
  });

  testWidgets('loading: a skeleton shaped like the page', (tester) async {
    final pending = Completer<FakeResponse>();
    final api = await signedInApi({...courseRoutes(), 'GET /me/home': (o) => pending.future});
    await bootApp(tester, api, settle: false);
    expect(find.byKey(const ValueKey('home-skeleton')), findsOneWidget);
    pending.complete(json(homeJson()));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('home-skeleton')), findsNothing);
  });

  group('layout', () {
    testWidgets('expanded and up: two columns, live + today left, to-do + announcements right, max width', (tester) async {
      await bootAt(tester, mondayMorning, () => busyHome(mondayMorning), size: const Size(1600, 1000));
      expect(find.byKey(const ValueKey('home-two-columns')), findsOneWidget);
      final live = tester.getRect(find.byKey(const ValueKey('home-live')));
      final today = tester.getRect(find.byKey(const ValueKey('home-today')));
      final todo = tester.getRect(find.byKey(const ValueKey('home-todo')));
      final ann = tester.getRect(find.byKey(const ValueKey('home-announcements')));
      expect(live.left, today.left);
      expect(todo.left, ann.left);
      expect(todo.left, greaterThan(live.right));
      expect(todo.top, live.top);
      expect(ann.right - live.left, lessThanOrEqualTo(1100));
    });

    testWidgets('expanded with nothing for the right column: one centred column', (tester) async {
      await bootAt(
        tester,
        mondayMorning,
        () => homeJson(serverNow: mondayMorning.millisecondsSinceEpoch, today: [today('m1', 0, 0, '08:10', '09:00')]),
        size: const Size(1280, 900),
      );
      expect(find.byKey(const ValueKey('home-one-column')), findsOneWidget);
    });

    testWidgets('compact: one column in reading order', (tester) async {
      await bootAt(tester, mondayMorning, () => busyHome(mondayMorning), size: const Size(390, 3000));
      expect(find.byKey(const ValueKey('home-one-column')), findsOneWidget);
      double top(String key) => tester.getTopLeft(find.byKey(ValueKey(key), skipOffstage: false)).dy;
      expect(top('home-live') < top('home-today'), isTrue);
      expect(top('home-today') < top('home-todo'), isTrue);
      expect(top('home-todo') < top('home-announcements'), isTrue);
    });

    for (final (width, scale) in [(320.0, 1.3), (320.0, 1.0), (390.0, 1.3)]) {
      testWidgets('no overflow at ${width.toInt()} px with text scale $scale', (tester) async {
        final summary = HomeSummary.fromJson(busyHome(mondayMorning), receivedAt: mondayMorning.millisecondsSinceEpoch);
        final staff = HomeSummary.fromJson({
          ...busyHome(mondayMorning),
          'live': [live('q9', role: 'owner', title: '一個很長很長很長的題目標題，用來測試換行與截斷', endsAt: mondayMorning.millisecondsSinceEpoch + 3600000)],
        }, receivedAt: mondayMorning.millisecondsSinceEpoch);
        for (final s in [summary, staff]) {
          await pumpApp(
            tester,
            const HomePage(),
            size: Size(width, 2400),
            textScale: scale,
            overrides: [
              homeProvider.overrideWith((ref) async => s),
              clockProvider.overrideWithValue(() => mondayMorning),
              authStateProvider.overrideWith(() => _SignedInAs('王大明老師')),
            ],
          );
          expect(tester.takeException(), isNull);
          expect(find.text('早安，王大明老師'), findsOneWidget);
        }
      });
    }
  });

  group('happening now', () {
    testWidgets('students: action button, done check state, countdown from the server clock, one tap away', (tester) async {
      // The server clock runs 5 minutes ahead of this device; the countdown follows the server.
      final serverNow = DateTime.now().millisecondsSinceEpoch + 5 * 60000;
      final api = await homeApi(
        () => homeJson(
          serverNow: serverNow,
          live: [
            live('at1', kind: 'attendance', done: true, title: '第 3 週點名'),
            live('q1', openedAt: serverNow - 90000, endsAt: serverNow + 90000),
            live('x1', activityKind: 'exam', done: true, title: '小考'),
            live('at2', kind: 'attendance', title: '第 4 週點名', openedAt: null),
          ],
        ),
        me: meJson(role: 'student'),
      );
      final c = await bootApp(tester, api);
      expect(find.text('第 3 週點名'), findsOneWidget);
      expect(find.text('微積分 · 點名'), findsNWidgets(2));
      expect(find.descendant(of: find.byKey(const ValueKey('home-live-done-at1')), matching: find.text('已簽到')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('home-live-done-x1')), matching: find.text('已作答')), findsOneWidget);
      expect(find.byKey(const ValueKey('home-live-action-at1')), findsNothing);
      expect(find.descendant(of: find.byKey(const ValueKey('home-live-action-q1')), matching: find.text('作答')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('home-live-action-at2')), matching: find.text('簽到')), findsOneWidget);
      expect(find.text('微積分 · 考卷'), findsOneWidget);
      final countdown = tester.widget<Text>(
        find.descendant(of: find.byKey(const ValueKey('home-live-q1')), matching: find.byKey(const ValueKey('countdown'))),
      );
      expect(countdown.data, anyOf('01:30', '01:29'));
      final progress = tester.widget<LinearProgressIndicator>(find.byKey(const ValueKey('home-live-progress-q1')));
      expect(progress.value, closeTo(0.5, 0.05));
      // No timer: "open" instead of a countdown, and no bar.
      expect(find.descendant(of: find.byKey(const ValueKey('home-live-at2')), matching: find.text('開放中')), findsOneWidget);
      expect(find.byKey(const ValueKey('home-live-progress-at2')), findsNothing);

      await tester.tap(find.text('第 3 週點名'));
      await pumpFrames(tester);
      expect(currentPath(c), '/courses/c1/attendance');
    });

    testWidgets('countdown semantics read the time left', (tester) async {
      final handle = tester.ensureSemantics();
      final now = mondayMorning.millisecondsSinceEpoch;
      await bootAt(
        tester,
        mondayMorning,
        () => homeJson(
          serverNow: now,
          live: [live('q1', endsAt: now + 90000)],
        ),
      );
      expect(find.bySemanticsLabel(RegExp('剩餘時間 01:30')), findsOneWidget);
      handle.dispose();
    });

    testWidgets('staff: 開啟控制台 opens the console, even for items marked done', (tester) async {
      final api = await homeApi(() => homeJson(live: [live('q1', role: 'owner', done: true)]));
      final c = await bootApp(tester, api);
      expect(find.byKey(const ValueKey('home-live-done-q1')), findsNothing);
      expect(find.descendant(of: find.byKey(const ValueKey('home-live-action-q1')), matching: find.text('開啟控制台')), findsOneWidget);
      await tester.tap(find.text('開啟控制台'));
      await pumpFrames(tester);
      expect(currentPath(c), '/courses/c1/live/q1');
    });

    test('live rows open the attendance tab, the console (staff) or the answering page (students)', () {
      HomeLive row(Map<String, dynamic> j) => HomeLive.fromJson(j);
      expect(homeLiveRoute(row(live('at1', kind: 'attendance'))), '/courses/c1/attendance');
      expect(homeLiveRoute(row(live('q1', role: 'owner'))), '/courses/c1/live/q1');
      expect(homeLiveRoute(row(live('q1', role: 'ta', activityKind: 'peer'))), '/courses/c1/live/q1');
      expect(homeLiveRoute(row(live('q1'))), '/courses/c1/live');
      expect(row(live('q1', role: 'ta')).role, CourseRole.ta);
    });

    test('action labels', () {
      final l = AppLocalizationsZh();
      HomeLive row(Map<String, dynamic> j) => HomeLive.fromJson(j);
      expect(homeLiveActionLabel(l, row(live('a', kind: 'attendance'))), '簽到');
      expect(homeLiveActionLabel(l, row(live('q'))), '作答');
      expect(homeLiveActionLabel(l, row(live('p', activityKind: 'peer'))), '查看');
      expect(homeLiveActionLabel(l, row(live('q', role: 'ta'))), '開啟控制台');
    });
  });

  group('today', () {
    final rows = [
      today('m1', 0, 0, '08:10', '09:00', title: '英文'),
      today('m2', 2, 3, '10:20', '12:10'),
      today('m3', 5, 6, '13:20', '15:10', title: '線性代數', location: null),
      today('m4', 7, 8, '15:30', '17:20', title: '普通物理'),
    ];

    testWidgets('timeline: finished muted, the class in progress filled, the next marked; tap opens the course', (tester) async {
      final c = await bootAt(tester, mondayMorning, () => homeJson(serverNow: mondayMorning.millisecondsSinceEpoch, today: rows));
      Finder inRow(String id, Finder f) => find.descendant(of: find.byKey(ValueKey('home-today-$id')), matching: f);
      expect(inRow('m2', find.text('上課中')), findsOneWidget);
      expect(inRow('m3', find.text('下一堂')), findsOneWidget);
      expect(find.text('上課中'), findsOneWidget);
      expect(find.text('下一堂'), findsOneWidget);
      // 10:30 in 10:20–12:10: 10 of 110 minutes, 100 left.
      final p = tester.widget<LinearProgressIndicator>(inRow('m2', find.byKey(const ValueKey('home-today-progress'))));
      expect(p.value, closeTo(10 / 110, 0.001));
      expect(inRow('m2', find.text('還剩 100 分鐘')), findsOneWidget);
      // The next class starts in 170 minutes: more than 2 h, so no "還有 N 分鐘".
      expect(find.byKey(const ValueKey('home-today-starts-in')), findsNothing);
      // Finished: a check, labelled for screen readers.
      expect(inRow('m1', find.byWidgetPredicate((w) => w is Icon && w.semanticLabel == '已結束')), findsOneWidget);
      expect(inRow('m4', find.byType(Icon)), findsNothing, reason: 'later classes: plain row, no icons');
      // Period and room under the name; the time range in a tag.
      expect(inRow('m1', find.textContaining('第1節')), findsOneWidget);
      expect(inRow('m2', find.text('第3–4節 · R101')), findsOneWidget);
      expect(inRow('m2', find.text('10:20–12:10')), findsOneWidget);
      expect(inRow('m1', find.text('08:10–09:00')), findsOneWidget);
      final ys = [
        for (final id in ['m1', 'm2', 'm3', 'm4']) tester.getTopLeft(find.byKey(ValueKey('home-today-$id'))).dy,
      ];
      expect(ys, [...ys]..sort());

      await tester.tap(find.text('線性代數'));
      await pumpFrames(tester);
      expect(currentPath(c), '/courses/c1/live');
    });

    testWidgets('between classes: the next one within 2 h counts down', (tester) async {
      final now = taipeiAt(12, 40);
      await bootAt(tester, now, () => homeJson(serverNow: now.millisecondsSinceEpoch, today: rows));
      expect(find.byKey(const ValueKey('home-today-current')), findsNothing);
      expect(find.descendant(of: find.byKey(const ValueKey('home-today-m3')), matching: find.text('下一堂')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('home-today-m3')), matching: find.text('40 分鐘後')), findsOneWidget);
    });
  });

  group('to-do', () {
    test('urgency', () {
      final now = DateTime(2026, 11, 23, 9);
      int inHours(num h) => now.add(Duration(minutes: (h * 60).round())).millisecondsSinceEpoch;
      expect(dueUrgency(inHours(-1), now), DueUrgency.urgent);
      expect(dueUrgency(inHours(23), now), DueUrgency.urgent);
      expect(dueUrgency(inHours(24), now), DueUrgency.urgent);
      expect(dueUrgency(inHours(25), now), DueUrgency.soon);
      expect(dueUrgency(inHours(72), now), DueUrgency.soon);
      expect(dueUrgency(inHours(73), now), DueUrgency.later);
      expect(dueUrgency(null, now), DueUrgency.later);
    });

    testWidgets('due chips coloured by urgency, relative text; staff see a submitted/roster bar', (tester) async {
      final now = DateTime(2026, 11, 23, 9);
      int inHours(int h) => now.add(Duration(hours: h)).millisecondsSinceEpoch;
      final c = await bootAt(
        tester,
        now,
        () => homeJson(
          serverNow: now.millisecondsSinceEpoch,
          todo: [
            todo('late', title: '遲交作業', dueAt: inHours(-2)),
            todo('h1', dueAt: inHours(15)),
            todo('h2', title: '讀書心得', dueAt: inHours(48)),
            todo('h3', title: '期末專題', dueAt: inHours(24 * 10)),
            todo('h4', title: '自由練習'),
            todo('r1', kind: 'review', title: '期中報告', courseId: 'c2', courseTitle: '線性代數', submitted: 12, roster: 40),
          ],
        ),
      );
      PaperTagVariant chip(String id) => tagVariant(tester, ValueKey('home-todo-due-$id'));
      expect(chip('late'), PaperTagVariant.brick);
      expect(chip('h1'), PaperTagVariant.brick);
      expect(chip('h2'), PaperTagVariant.normal);
      expect(chip('h3'), PaperTagVariant.muted);
      expect(chip('h4'), PaperTagVariant.muted);
      Finder inRow(String id, Finder f) => find.descendant(of: find.byKey(ValueKey('home-todo-$id')), matching: f);
      expect(inRow('late', find.text('已截止')), findsOneWidget);
      expect(inRow('h1', find.text('明天 00:00')), findsOneWidget);
      expect(inRow('h1', find.text('微積分 · 待繳交')), findsOneWidget);
      expect(inRow('h4', find.text('無截止期限')), findsOneWidget);
      await tester.scrollUntilVisible(find.text('期中報告'), 200);
      expect(inRow('r1', find.text('線性代數 · 待查看繳交')), findsOneWidget);
      expect(inRow('r1', find.text('已繳 12/40')), findsOneWidget);
      final bar = tester.widget<LinearProgressIndicator>(inRow('r1', find.byType(LinearProgressIndicator)));
      expect(bar.value, closeTo(0.3, 0.001));
      expect(inRow('h1', find.byType(LinearProgressIndicator)), findsNothing);

      await tester.ensureVisible(find.text('期中報告'));
      await tester.pump();
      await tester.tap(find.text('期中報告'));
      await pumpFrames(tester);
      expect(currentPath(c), '/courses/c2/assignments/r1');
    });

    test('relative due times', () {
      final l = AppLocalizationsZh();
      final now = DateTime(2026, 11, 23, 9); // Monday
      int at(int day, int h, int m) => DateTime(2026, 11, day, h, m).millisecondsSinceEpoch;
      expect(relativeDue(l, at(23, 23, 59), now), '今天 23:59');
      expect(relativeDue(l, at(24, 8, 0), now), '明天 08:00');
      expect(relativeDue(l, at(27, 17, 30), now), '週五 17:30');
      expect(relativeDue(l, at(30, 12, 0), now), '11/30 12:00');
      expect(relativeDue(l, at(23, 8, 0), now), '已截止');
    });
  });

  group('announcements', () {
    test('relative times', () {
      final l = AppLocalizationsZh();
      final now = DateTime(2026, 11, 23, 15);
      int ago(Duration d) => now.subtract(d).millisecondsSinceEpoch;
      expect(relativePast(l, ago(const Duration(seconds: 20)), now), '剛剛');
      expect(relativePast(l, ago(const Duration(minutes: 5)), now), '5 分鐘前');
      expect(relativePast(l, ago(const Duration(hours: 3)), now), '3 小時前');
      expect(relativePast(l, ago(const Duration(hours: 20)), now), '昨天');
      expect(relativePast(l, ago(const Duration(days: 4)), now), '4 天前');
      expect(relativePast(l, DateTime(2026, 11, 2, 9).millisecondsSinceEpoch, now), '11/2');
      expect(relativePast(l, DateTime(2025, 11, 2, 9).millisecondsSinceEpoch, now), '2025/11/2');
    });

    testWidgets('unread bold with a dot, course initial, relative time; tap opens it', (tester) async {
      final ms = mondayMorning.millisecondsSinceEpoch;
      final c = await bootAt(
        tester,
        mondayMorning,
        () => homeJson(
          serverNow: ms,
          announcements: [
            ann('n1', publishedAt: ms - 5 * 60000),
            ann('n2', read: true, courseId: 'c2', courseTitle: '線性代數'),
          ],
          unread: 3,
        ),
      );
      expect(find.text('3 則未讀'), findsOneWidget);
      expect(find.byKey(const ValueKey('home-ann-unread-n1')), findsOneWidget);
      expect(find.byKey(const ValueKey('home-ann-unread-n2')), findsNothing);
      expect(tester.widget<Text>(find.text('公告 n1')).style?.fontWeight, FontWeight.w700);
      expect(tester.widget<Text>(find.text('公告 n2')).style?.fontWeight, FontWeight.w400);
      expect(find.text('微積分 · 5 分鐘前'), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('home-ann-n2')), matching: find.byType(CourseSpine)), findsOneWidget);

      await tester.tap(find.text('公告 n1'));
      await pumpFrames(tester);
      expect(currentPath(c), '/courses/c1/announcements/n1');
    });

    testWidgets('mark all read: one call per course with unread rows, then a reload', (tester) async {
      var read = false;
      final api = await homeApi(
        () => homeJson(
          announcements: [
            ann('n1', read: read),
            ann('n2', read: read, courseId: 'c2', courseTitle: '線性代數'),
            ann('n3', read: true, courseId: 'c3', courseTitle: '英文'),
          ],
          unread: read ? 0 : 2,
        ),
        extra: {
          'PUT /courses/c1/announcements/read': (o) async {
            read = true;
            return json({});
          },
          'PUT /courses/c2/announcements/read': (o) async => json({}),
        },
      );
      await bootApp(tester, api);
      final before = api.calls('GET', '/me/home').length;
      await tester.tap(find.byKey(const ValueKey('home-mark-all-read')));
      await tester.pumpAndSettle();
      expect(api.calls('PUT', '/courses/c1/announcements/read'), hasLength(1));
      expect(api.calls('PUT', '/courses/c2/announcements/read'), hasLength(1));
      expect(api.calls('PUT', '/courses/c3/announcements/read'), isEmpty);
      expect(api.calls('GET', '/me/home').length, before + 1);
      expect(find.byKey(const ValueKey('home-unread-count')), findsNothing);
      expect(find.byKey(const ValueKey('home-mark-all-read')), findsNothing);
    });
  });

  testWidgets('error: translated message, request id, retry', (tester) async {
    var calls = 0;
    final api = await signedInApi({
      ...courseRoutes(),
      'GET /me/home': (o) async => ++calls == 1 ? FakeResponse.error(500, 'common.errInternal') : json(homeJson()),
    });
    await bootApp(tester, api);
    await tester.tap(find.text('重試'));
    await tester.pumpAndSettle();
    expect(find.text('一切就緒'), findsOneWidget);
  });

  testWidgets('a failed background refresh keeps the data and says so', (tester) async {
    var calls = 0;
    final api = await signedInApi({
      ...courseRoutes(),
      'GET /me/home': (o) async =>
          ++calls == 1 ? json(homeJson(announcements: [ann('n1')])) : FakeResponse.error(503, 'common.errUnavailable'),
    });
    await bootApp(tester, api);
    await tester.pump(HomePage.refreshEvery);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('home-refresh-failed')), findsOneWidget);
    await tester.scrollUntilVisible(find.text('公告 n1'), 200);
    expect(find.text('公告 n1'), findsOneWidget);
  });

  testWidgets('refreshes every 30 s while visible, not behind another tab, and right away on return', (tester) async {
    final api = await homeApi(homeJson);
    await bootApp(tester, api);
    int calls() => api.calls('GET', '/me/home').length;
    expect(calls(), 1);
    await tester.pump(HomePage.refreshEvery);
    await tester.pumpAndSettle();
    expect(calls(), 2);

    await tester.tap(find.text('課表'));
    await tester.pumpAndSettle();
    await tester.pump(HomePage.refreshEvery * 3);
    await tester.pumpAndSettle();
    expect(calls(), 2);

    await tester.tap(find.text('首頁'));
    await tester.pumpAndSettle();
    expect(calls(), 3);
  });

  testWidgets('a background app or tab fetches nothing; on return only if the data is due', (tester) async {
    final api = await homeApi(homeJson);
    await bootApp(tester, api);
    int calls() => api.calls('GET', '/me/home').length;
    void background() {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    }

    void foreground() {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    }

    expect(calls(), 1);
    // Away briefly: the data is still fresh, so coming back (or a window refocus) costs nothing.
    background();
    await tester.pump(const Duration(seconds: 5));
    foreground();
    await tester.pumpAndSettle();
    expect(calls(), 1);

    // Away for a long time: no polling meanwhile, one fetch on return.
    background();
    await tester.pump(HomePage.refreshEvery * 4);
    await tester.pumpAndSettle();
    expect(calls(), 1);
    foreground();
    await tester.pumpAndSettle();
    expect(calls(), 2);

    // A blurred but shown window (inactive) keeps polling.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump(HomePage.refreshEvery);
    await tester.pumpAndSettle();
    expect(calls(), 3);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(calls(), 3);
  });

  testWidgets('a quick tab switch on fresh data does not fetch', (tester) async {
    final api = await homeApi(homeJson);
    await bootApp(tester, api);
    int calls() => api.calls('GET', '/me/home').length;
    await tester.tap(find.text('課表'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('首頁'));
    await tester.pumpAndSettle();
    expect(calls(), 1);
  });

  testWidgets('idle: no input for a while stops polling; the next input catches up', (tester) async {
    final api = await homeApi(homeJson);
    await bootApp(tester, api);
    int calls() => api.calls('GET', '/me/home').length;
    await tester.pump(HomePage.idleCheck * 2);
    await tester.pumpAndSettle();
    final idle = calls();
    await tester.pump(HomePage.refreshEvery * 10);
    await tester.pumpAndSettle();
    expect(calls(), idle, reason: 'nobody touched the page: no more polling');

    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: const Offset(10, 10));
    await gesture.moveTo(const Offset(20, 20));
    await tester.pumpAndSettle();
    expect(calls(), idle + 1);
    await gesture.removePointer();
  });

  testWidgets('offline: no polling; back online fetches if due', (tester) async {
    final api = await homeApi(homeJson);
    await bootApp(tester, api);
    int calls() => api.calls('GET', '/me/home').length;
    api.connectivity.add([ConnectivityResult.none]);
    await tester.pump(HomePage.refreshEvery * 3);
    await tester.pumpAndSettle();
    expect(calls(), 1);
    api.connectivity.add([ConnectivityResult.wifi]);
    await tester.pumpAndSettle();
    expect(calls(), 2);
  });

  testWidgets('pull to refresh always fetches', (tester) async {
    final api = await homeApi(homeJson);
    await bootApp(tester, api);
    int calls() => api.calls('GET', '/me/home').length;
    await tester.fling(find.byKey(const ValueKey('home-greeting')), const Offset(0, 400), 1000);
    await tester.pumpAndSettle();
    expect(calls(), 2);
  });
}
