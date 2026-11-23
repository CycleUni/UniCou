import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/time/clock.dart';
import 'package:unicou_app/features/courses/course_models.dart';
import 'package:unicou_app/features/home/home_labels.dart';
import 'package:unicou_app/features/home/home_models.dart';
import 'package:unicou_app/features/home/home_page.dart';
import 'package:unicou_app/l10n/gen/app_localizations_zh.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

/// Monday 2026-11-23 10:30 in Asia/Taipei.
final mondayMorning = DateTime.utc(2026, 11, 23, 2, 30);

Map<String, dynamic> live(
  String id, {
  String kind = 'activity',
  String? activityKind = 'question',
  String role = 'student',
  bool done = false,
  int? endsAt,
  String title = '第一題',
}) => {
  'course_id': 'c1',
  'course_title': '微積分',
  'kind': kind,
  'id': id,
  'title': title,
  'activity_kind': kind == 'attendance' ? null : activityKind,
  'phase': 'open',
  'opened_at': 1,
  'ends_at': endsAt,
  'role': role,
  'done': done,
};

Map<String, dynamic> today(String id, int from, int to, String start, String end, {String title = '微積分', String? location = 'R101'}) => {
  'course_id': 'c1',
  'course_title': title,
  'meeting_id': id,
  'period_from': from,
  'period_to': to,
  'from_label': '${from + 1}',
  'to_label': '${to + 1}',
  'start_time': start,
  'end_time': end,
  'location': location,
};

Map<String, dynamic> ann(String id, {bool read = false}) => {
  'course_id': 'c1',
  'course_title': '微積分',
  'id': id,
  'title': '公告 $id',
  'published_at': 1700000000000,
  'is_read': read,
};

Future<FakeApi> homeApi(Map<String, dynamic> Function() home, {Map<String, dynamic>? me, Routes extra = const {}}) =>
    signedInApi({...courseRoutes(), 'GET /me/home': (o) async => json(home()), ...extra}, me: me);

void main() {
  testWidgets('signed-in landing: four sections with their empty states', (tester) async {
    final api = await homeApi(homeJson);
    final c = await bootApp(tester, api);
    expect(currentPath(c), '/home');
    expect(find.text('現在進行中'), findsOneWidget);
    expect(find.text('目前沒有進行中的點名或題目'), findsOneWidget);
    expect(find.text('今天沒有課'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('尚無公告'), 200);
    expect(find.text('沒有待辦事項'), findsOneWidget);
    expect(find.text('尚無公告'), findsOneWidget);
    expect(find.byKey(const ValueKey('home-one-column')), findsOneWidget);
  });

  testWidgets('expanded and up: two columns', (tester) async {
    final api = await homeApi(homeJson);
    await bootApp(tester, api, size: const Size(1280, 900));
    expect(find.byKey(const ValueKey('home-two-columns')), findsOneWidget);
    expect(find.text('最新公告'), findsOneWidget);
  });

  testWidgets('live: done state for students, countdown from the server clock, one tap to the course page', (tester) async {
    // The server clock runs 5 minutes ahead of this device; the countdown follows the server.
    final serverNow = DateTime.now().millisecondsSinceEpoch + 5 * 60000;
    final api = await homeApi(
      () => homeJson(
        serverNow: serverNow,
        live: [
          live('at1', kind: 'attendance', done: true, title: '第 3 週點名'),
          live('q1', endsAt: serverNow + 90000),
          live('x1', activityKind: 'exam', done: true, title: '小考'),
        ],
      ),
      me: meJson(role: 'student'),
    );
    final c = await bootApp(tester, api);
    expect(find.text('第 3 週點名'), findsOneWidget);
    expect(find.text('微積分 · 點名'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('home-live-done-at1')), matching: find.text('已簽到')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('home-live-done-x1')), matching: find.text('已作答')), findsOneWidget);
    expect(find.text('微積分 · 考卷'), findsOneWidget);
    final countdown = tester.widget<Text>(
      find.descendant(of: find.byKey(const ValueKey('home-live-q1')), matching: find.byKey(const ValueKey('countdown'))),
    );
    expect(countdown.data, anyOf('01:30', '01:29'));

    await tester.tap(find.text('第 3 週點名'));
    await pumpFrames(tester);
    expect(currentPath(c), '/courses/c1/attendance');
  });

  test('live rows open the attendance tab, the console (staff) or the answering page (students)', () {
    HomeLive row(Map<String, dynamic> j) => HomeLive.fromJson(j);
    expect(homeLiveRoute(row(live('at1', kind: 'attendance'))), '/courses/c1/attendance');
    expect(homeLiveRoute(row(live('q1', role: 'owner'))), '/courses/c1/live/q1');
    expect(homeLiveRoute(row(live('q1', role: 'ta', activityKind: 'peer'))), '/courses/c1/live/q1');
    expect(homeLiveRoute(row(live('q1'))), '/courses/c1/live');
    expect(row(live('q1', role: 'ta')).role, CourseRole.ta);
  });

  testWidgets('today: time order, the class in progress and the next one highlighted; tap opens the course', (tester) async {
    final api = await homeApi(
      () => homeJson(
        serverNow: mondayMorning.millisecondsSinceEpoch,
        today: [
          today('m1', 0, 0, '08:10', '09:00', title: '英文'),
          today('m2', 2, 3, '10:20', '12:10'),
          today('m3', 5, 6, '13:20', '15:10', title: '線性代數', location: null),
          today('m4', 7, 8, '15:30', '17:20', title: '普通物理'),
        ],
      ),
    );
    final c = await bootApp(tester, api, extra: [clockProvider.overrideWithValue(() => mondayMorning)]);
    expect(find.descendant(of: find.byKey(const ValueKey('home-today-m2')), matching: find.text('上課中')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('home-today-m3')), matching: find.text('下一堂')), findsOneWidget);
    expect(find.text('上課中'), findsOneWidget);
    expect(find.text('下一堂'), findsOneWidget);
    expect(tester.widget<ListTile>(find.byKey(const ValueKey('home-today-m2'))).selected, isTrue);
    // Class periods with the course's times.
    expect(find.descendant(of: find.byKey(const ValueKey('home-today-m1')), matching: find.text('第1節')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('home-today-m2')), matching: find.text('第3–4節')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('home-today-m2')), matching: find.text('10:20–12:10 · R101')), findsOneWidget);
    final ys = [
      for (final id in ['m1', 'm2', 'm3', 'm4']) tester.getTopLeft(find.byKey(ValueKey('home-today-$id'))).dy,
    ];
    expect(ys, [...ys]..sort());

    await tester.tap(find.text('線性代數'));
    await pumpFrames(tester);
    expect(currentPath(c), '/courses/c1/live');
  });

  testWidgets('todo: students see what to hand in with a relative due time; staff see submitted / roster', (tester) async {
    final now = DateTime.now();
    final tomorrow = DateTime(now.year, now.month, now.day + 1, 23, 59).millisecondsSinceEpoch;
    final api = await homeApi(
      () => homeJson(
        todo: [
          {'kind': 'submit', 'course_id': 'c1', 'course_title': '微積分', 'assignment_id': 'h1', 'title': '作業一', 'due_at': tomorrow},
          {'kind': 'submit', 'course_id': 'c1', 'course_title': '微積分', 'assignment_id': 'h2', 'title': '讀書心得', 'due_at': null},
          {
            'kind': 'review',
            'course_id': 'c2',
            'course_title': '線性代數',
            'assignment_id': 'h3',
            'title': '期中報告',
            'due_at': null,
            'submitted_count': 12,
            'roster_count': 40,
          },
        ],
      ),
    );
    final c = await bootApp(tester, api);
    await tester.scrollUntilVisible(find.text('期中報告'), 200);
    expect(find.text('微積分 · 待繳交 · 截止 明天 23:59'), findsOneWidget);
    expect(find.text('微積分 · 待繳交 · 無截止期限'), findsOneWidget);
    expect(find.text('線性代數 · 待查看繳交 · 已繳 12/40 · 無截止期限'), findsOneWidget);

    await tester.tap(find.text('作業一'));
    await pumpFrames(tester);
    expect(currentPath(c), '/courses/c1/assignments/h1');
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

  testWidgets('announcements: unread dots and count; tap opens the announcement', (tester) async {
    final api = await homeApi(() => homeJson(announcements: [ann('n1'), ann('n2', read: true)], unread: 3));
    final c = await bootApp(tester, api);
    await tester.scrollUntilVisible(find.text('公告 n2'), 200);
    expect(find.text('3 則未讀'), findsOneWidget);
    expect(find.byKey(const ValueKey('home-ann-unread-n1')), findsOneWidget);
    expect(find.byKey(const ValueKey('home-ann-unread-n2')), findsNothing);

    await tester.tap(find.text('公告 n1'));
    await pumpFrames(tester);
    expect(currentPath(c), '/courses/c1/announcements/n1');
  });

  testWidgets('error: translated message, request id, retry', (tester) async {
    var calls = 0;
    final api = await signedInApi({
      ...courseRoutes(),
      'GET /me/home': (o) async => ++calls == 1 ? FakeResponse.error(500, 'common.errInternal') : json(homeJson()),
    });
    await bootApp(tester, api);
    expect(find.text('錯誤代碼：req-500'), findsOneWidget);
    await tester.tap(find.text('重試'));
    await tester.pumpAndSettle();
    expect(find.text('現在進行中'), findsOneWidget);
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

  testWidgets('refreshes when the app comes back to the foreground; pull to refresh', (tester) async {
    final api = await homeApi(homeJson);
    await bootApp(tester, api);
    int calls() => api.calls('GET', '/me/home').length;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    final before = calls();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(calls(), before + 1);

    await tester.fling(find.text('現在進行中'), const Offset(0, 400), 1000);
    await tester.pumpAndSettle();
    expect(calls(), before + 2);
  });
}
