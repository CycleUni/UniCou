import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/routing/router.dart';
import 'package:unicou_app/core/theme/app_icons.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../exam/exam_fixtures.dart';

const large = Size(1280, 900);

Future<FakeApi> staffApi(
  Routes extra, {
  Map<String, dynamic>? activity,
  List<Map<String, dynamic>> responses = const [],
  bool anonymous = false,
}) => signedInApi({
  ...activityRoutes(
    list: [activityRow()],
    activity: activity ?? activityJson(status: 'open'),
    responses: responses,
    anonymous: anonymous,
  ),
  ...extra,
});

Map<String, Object?> staffStats({int o1 = 0, int o2 = 0, int correct = 0}) => {
  'activity_id': 'q1',
  'run_no': 1,
  ...statsJson(o1: o1, o2: o2, correct: correct, users: [for (var i = 0; i < o1 + o2; i++) 's$i']),
};

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  testWidgets('the class as dots over the tools; a low window gives their room to the answers and keeps the figure', (tester) async {
    for (final (size, dots) in [(const Size(1280, 900), true), (const Size(951, 520), false)]) {
      final api = await staffApi(const {}, activity: activityJson(status: 'open'));
      await bootApp(tester, api, location: '/courses/c1/live', size: size, settle: false);
      await connectLive(tester, api, activities: [liveActivity(withKey: true)]);
      api.live.last.push('stats.update', seq: 2, data: {'activity_id': 'q1', 'run_no': 1, ...statsJson(o1: 3, o2: 1)});
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('class-dots')), dots ? findsOneWidget : findsNothing, reason: '$size');
      expect(find.text('已作答 4 / 30'), findsOneWidget, reason: '$size');
      expect(tester.takeException(), isNull, reason: '$size');
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('nothing playing: ready questions; play → the console of that question', (tester) async {
    final api = await staffApi({
      'POST /activities/q1/open': (o) async => json({'activity_id': 'q1', 'run_no': 1, 'phase': 'open', 'ends_at': null}),
    });
    final c = await bootApp(tester, api, location: '/courses/c1/live', settle: false);
    await connectLive(tester, api);
    expect(find.byKey(const ValueKey('nothing-playing')), findsOneWidget);
    expect(find.byKey(const ValueKey('ready-q1')), findsOneWidget);
    // Ready questions and drafts (D9) are listed side by side.
    final lists = api.calls('GET', '/courses/c1/activities');
    expect(lists.where((r) => r.queryParameters['status'] == 'ready'), hasLength(1));
    expect(lists.where((r) => r.queryParameters['status'] == 'draft'), hasLength(1));

    await tester.tap(find.byKey(const ValueKey('play-q1')));
    await settle(tester);
    expect(api.calls('POST', '/activities/q1/open'), hasLength(1));
    expect(currentPath(c), '/courses/c1/live/q1');
    api.live.last.push('activity.opened', seq: 2, data: liveActivity(withKey: true));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('live-stop')), findsOneWidget);
    expect(find.byKey(const ValueKey('countdown')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a question written on the questions tab is listed on coming back', (tester) async {
    var rows = [activityRow()];
    final api = await staffApi({
      'GET /courses/c1/activities': (o) async =>
          json({'results': o.queryParameters['status'] == 'draft' ? const <Object>[] : rows, 'next_cursor': null}),
    });
    final c = await bootApp(tester, api, location: '/courses/c1/live', settle: false);
    await connectLive(tester, api);
    expect(find.byKey(const ValueKey('ready-q9')), findsNothing);

    c.read(routerProvider).go('/courses/c1/activities');
    await settle(tester);
    rows = [activityRow(id: 'q9'), ...rows];
    c.read(routerProvider).go('/courses/c1/live');
    await settle(tester);
    expect(find.byKey(const ValueKey('ready-q9')), findsOneWidget);
    expect(find.byKey(const ValueKey('ready-q1')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('opened on an open question: the first live state does not read it again, a new run does', (tester) async {
    final api = await staffApi(const {});
    await bootApp(tester, api, location: '/courses/c1/live/q1', settle: false);
    await settle(tester);
    expect(api.calls('GET', '/activities/q1'), hasLength(1));
    await connectLive(tester, api, activities: [liveActivity(withKey: true, answered: 0)]);
    await settle(tester);
    expect(api.calls('GET', '/activities/q1'), hasLength(1));
    api.live.last.push('activity.opened', seq: 2, data: liveActivity(withKey: true, runNo: 2));
    await settle(tester);
    expect(api.calls('GET', '/activities/q1').length, greaterThan(1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('large: three columns; stats push updates the chart and refetches the answer list', (tester) async {
    var responses = <Map<String, dynamic>>[];
    final api = await staffApi({
      'GET /activities/q1/responses': (o) async =>
          json({'source': 'live', 'phase': 'open', 'anonymous': false, 'results': responses, 'next_cursor': null}),
    });
    await bootApp(tester, api, location: '/courses/c1/live', size: large, settle: false);
    await connectLive(tester, api, activities: [liveActivity(withKey: true, answered: 0)]);
    expect(find.byKey(const ValueKey('console-two-columns')), findsOneWidget);
    expect(find.text('已作答 0 / 30'), findsOneWidget);
    expect(find.byKey(const ValueKey('no-responses')), findsOneWidget);
    expect(api.live.last.sent.map((m) => m['type']), contains('view'));

    responses = [
      responseJson('r1', correct: true),
      responseJson('r2', user: 's2', name: '學生乙', options: ['o2'], correct: false),
      responseJson('r3', user: 's3', name: '學生丙', correct: true),
    ];
    api.live.last.push('stats.update', seq: 2, data: staffStats(o1: 2, o2: 1, correct: 2));
    await tester.pumpAndSettle();
    expect(find.text('已作答 3 / 30'), findsOneWidget);
    expect(find.text('2 票 · 67%'), findsOneWidget);
    expect(find.text('1 票 · 33%'), findsOneWidget);
    // How many are right would point at the key: not while it is hidden.
    expect(find.text('答對 2 人（67%）'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('live-toggle-key')));
    await tester.pumpAndSettle();
    expect(find.text('答對 2 人（67%）'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3)); // the list follows within ReloadGate's gap
    await tester.pumpAndSettle();
    expect(find.text('學生乙'), findsOneWidget);
    expect(find.text('作答名單（3）'), findsOneWidget);

    // After reveal the de-identified student copy follows the staff one; the console keeps its own.
    api.live.last.push(
      'stats.update',
      seq: 3,
      data: {...statsJson(o1: 2, o2: 1), 'activity_id': 'q1', 'run_no': 1, 'audience': 'students'},
    );
    await tester.pumpAndSettle();
    expect(find.text('答對 2 人（67%）'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('controls: extend, allow revise, reveal, names on projector, stop → settling row → settled', (tester) async {
    final patches = <Map<String, dynamic>>[];
    var activity = activityJson(status: 'open');
    final api = await staffApi({
      'GET /activities/q1': (o) async => json(activity),
      'PATCH /activities/q1/live': (o) async {
        final b = bodyOf(o);
        patches.add(b);
        return json({
          'activity_id': 'q1',
          'run_no': 1,
          'phase': 'open',
          'opened_at': 0,
          'ends_at': DateTime.now().millisecondsSinceEpoch + 120000,
          'allow_revise': b['allow_revise'] ?? false,
          'revealed': b['revealed'] ?? false,
          'show_names': b['show_names'] ?? false,
        });
      },
      'POST /activities/q1/close': (o) async => json({'status': 'closing', 'closed_at': DateTime.now().millisecondsSinceEpoch}),
      'POST /activities/q1/open': (o) async => json({'activity_id': 'q1', 'run_no': 1, 'phase': 'open', 'ends_at': null}),
    });
    await bootApp(tester, api, location: '/courses/c1/live', size: large, settle: false);
    await connectLive(tester, api, activities: [liveActivity(withKey: true)]);

    await tester.tap(find.byKey(const ValueKey('live-extend-30')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('live-allow-revise')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('live-reveal')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('live-show-names')));
    await tester.pumpAndSettle();
    // Showing names on the projector asks first (the whole class sees them).
    expect(find.text('確定要在投影畫面顯示姓名嗎？'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    expect(patches, [
      {'extend_sec': 30},
      {'allow_revise': true},
      {'revealed': true},
      {'show_names': true},
    ]);
    expect(tester.widget<UChip>(find.byKey(const ValueKey('live-show-names'))).selected, isTrue);

    await tester.tap(find.byKey(const ValueKey('live-stop')));
    await tester.pumpAndSettle();
    // Ending answering asks first; keeping it open sends nothing.
    expect(find.text('結束作答？'), findsOneWidget);
    await tester.tap(find.text('取消').last);
    await tester.pumpAndSettle();
    expect(api.calls('POST', '/activities/q1/close'), isEmpty);
    await tester.tap(find.byKey(const ValueKey('live-stop')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await pumpFrames(tester);
    expect(api.calls('POST', '/activities/q1/close'), hasLength(1));

    // Non-blocking stop: straight back to the question list, its row settling in the background.
    expect(find.byKey(const ValueKey('activity-q1')), findsOneWidget);
    expect(find.text('結算中…'), findsWidgets);
    expect(find.byKey(const ValueKey('live-stop')), findsNothing);

    api.live.last.push('activity.closed', seq: 2, data: {'activity_id': 'q1', 'closed_at': 0, 'reason': 'manual'});
    await pumpFrames(tester);
    expect(find.text('結算中…'), findsWidgets);

    // Settled: the row clears its pending state.
    activity = activityJson(status: 'closed', revealed: true);
    api.live.last.push('activity.settled', seq: 3, data: {'activity_id': 'q1', 'run_no': 1, 'response_count': 0});
    await tester.pumpAndSettle();
    expect(find.text('結算中…'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('extending past the hard cap is explained', (tester) async {
    final api = await staffApi({'PATCH /activities/q1/live': (o) async => FakeResponse.error(409, 'live.errExtendBeyondCap')});
    await bootApp(tester, api, location: '/courses/c1/live', size: large, settle: false);
    await connectLive(tester, api, activities: [liveActivity(withKey: true)]);
    await tester.tap(find.byKey(const ValueKey('live-extend-60')));
    await tester.pumpAndSettle();
    expect(find.text('延長後會超過最長開放時間'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('anonymous: answers without names and no "names on projector"', (tester) async {
    final api = await staffApi(
      {},
      activity: activityJson(status: 'open', anonymous: true),
      anonymous: true,
      responses: [
        {...responseJson('r1', correct: true)}
          ..remove('user_id')
          ..remove('display_name'),
      ],
    );
    await bootApp(tester, api, location: '/courses/c1/live', size: large, settle: false);
    await connectLive(tester, api, activities: [liveActivity(anonymous: true, withKey: true)]);
    expect(find.byKey(const ValueKey('live-show-names')), findsNothing);
    expect(find.descendant(of: find.byKey(const ValueKey('resp-r1')), matching: find.text('匿名')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('compact: question, chart and answers stack; no "end class" button', (tester) async {
    final api = await staffApi({});
    await bootApp(tester, api, location: '/courses/c1/live', settle: false);
    await connectLive(tester, api);
    expect(find.byKey(const ValueKey('nothing-playing')), findsOneWidget);
    expect(find.byKey(const ValueKey('end-class')), findsNothing);

    api.live.last.push('activity.opened', seq: 2, data: liveActivity(withKey: true));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('console-two-columns')), findsNothing);
    expect(find.byKey(const ValueKey('vote-bars')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('ending a question: confirmed, then the toast offers to reopen it', (tester) async {
    final api = await staffApi({
      'GET /activities/q1': (o) async => json(activityJson(status: 'open')),
      'POST /activities/q1/close': (o) async => json({'status': 'closing', 'closed_at': DateTime.now().millisecondsSinceEpoch}),
      'POST /activities/q1/open': (o) async => json({'activity_id': 'q1', 'run_no': 1, 'phase': 'open', 'ends_at': null}),
    });
    await bootApp(tester, api, location: '/courses/c1/live', size: large, settle: false);
    await connectLive(tester, api, activities: [liveActivity(withKey: true)]);
    await tester.tap(find.byKey(const ValueKey('live-stop')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    // Short pumps only: pumpAndSettle would run out the toast's 8 s before looking for it.
    await pumpFrames(tester);
    expect(api.calls('POST', '/activities/q1/close'), hasLength(1));
    expect(find.text('已結束作答'), findsOneWidget);
    await tester.tap(find.text('復原（重新開放）'));
    await tester.pumpAndSettle();
    expect(api.calls('POST', '/activities/q1/open'), hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('phone no-ready hint names both Manage and Questions', (tester) async {
    final api = await signedInApi({...activityRoutes(list: const [])});
    await bootApp(tester, api, location: '/courses/c1/live', size: const Size(390, 844), settle: false);
    await connectLive(tester, api);
    expect(find.byKey(const ValueKey('no-ready')), findsOneWidget);
    expect(find.textContaining('管理'), findsWidgets);
    expect(find.textContaining('題目'), findsWidgets);
    expect(find.text('尚無可開放作答的題目。請至「題目與考卷」（手機版在「管理」裡）新增題目。'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  group('an open question on the control screen (it may be mirrored to the class)', () {
    Finder marks(String key) => find.descendant(of: find.byKey(ValueKey(key)), matching: find.byIcon(AppIcons.circleCheck));
    Finder wrong(String key) => find.descendant(of: find.byKey(ValueKey(key)), matching: find.byIcon(AppIcons.circleX));
    final toggle = find.byKey(const ValueKey('live-toggle-key'));

    Future<FakeApi> openConsole(WidgetTester tester, {Size size = large, bool revealed = false, bool withKey = true}) async {
      final api = await staffApi(
        {
          'GET /activities/q1/stats': (o) async => json({'source': 'live', 'phase': 'open', 'stats': staffStats(o1: 1, o2: 1, correct: 1)}),
        },
        activity: activityJson(status: 'open', withKey: withKey, revealed: revealed),
        responses: [
          responseJson('r1', correct: withKey ? true : null),
          responseJson('r2', user: 's2', name: '學生乙', options: ['o2'], correct: withKey ? false : null),
        ],
      );
      await bootApp(tester, api, location: '/courses/c1/live/q1', size: size, settle: false);
      await connectLive(
        tester,
        api,
        activities: [liveActivity(withKey: withKey, revealed: revealed)],
      );
      await settle(tester);
      return api;
    }

    void expectHidden() {
      expect(marks('vote-bars'), findsNothing);
      expect(find.byKey(const ValueKey('correct-rate')), findsNothing);
      expect(marks('resp-r1'), findsNothing);
      expect(wrong('resp-r2'), findsNothing);
    }

    void expectShown() {
      expect(marks('vote-bars'), findsOneWidget);
      expect(marks('resp-r1'), findsOneWidget);
      expect(wrong('resp-r2'), findsOneWidget);
    }

    testWidgets('neither the key nor who is wrong shows until asked for; a new run hides them again', (tester) async {
      final api = await openConsole(tester);
      expectHidden();
      expect(find.text('顯示正確答案'), findsOneWidget);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expectShown();
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expectHidden();

      await tester.tap(toggle);
      await tester.pumpAndSettle();
      api.live.last.push('activity.opened', seq: 2, data: liveActivity(withKey: true, runNo: 2));
      await settle(tester);
      expect(marks('vote-bars'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('the phone hides them too', (tester) async {
      await openConsole(tester, size: const Size(390, 844));
      expectHidden();
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('answering ended: they show by themselves, and the switch is gone', (tester) async {
      final api = await openConsole(tester);
      expectHidden();
      api.live.last.push('activity.closed', seq: 2, data: {'activity_id': 'q1', 'run_no': 1});
      await settle(tester);
      expectShown();
      expect(toggle, findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('the key is published while it is open: the class has it, so it shows here', (tester) async {
      await openConsole(tester, revealed: true);
      expectShown();
      expect(toggle, findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a question without a key has nothing to show', (tester) async {
      await openConsole(tester, withKey: false);
      expect(toggle, findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets('open exam hides correct marks by default behind Show answer key toggle and resets on reopen', (tester) async {
    final api = await signedInApi({
      ...activityRoutes(
        list: [activityRow()],
        activity: examJson(status: 'open'),
        stats: {
          'answered_count': 2,
          'roster_count': 30,
          'items': [
            {
              'item_id': 'i1',
              'type': 'single',
              'answered_count': 2,
              'option_counts': {'i1a': 2, 'i1b': 0},
              'correct_count': 2,
              'answered_user_ids': ['s1', 's2'],
            },
          ],
        },
        responses: [
          responseJson('r1', options: ['i1a'], correct: true),
        ],
      ),
      'GET /activities/q1/windows': (o) async =>
          json({'general_ended_at': null, 'extensions': <Object>[], 'makeup_open': false, 'makeup_now': <Object>[]}),
      'GET /activities/q1/exam-stats': (o) async => json(examStatsJson()),
    });
    final openExamLive = liveActivity(
      kind: 'exam',
      phase: 'open',
      withKey: true,
      items: [
        examItem('i1'),
        examItem('i2', type: 'text', prompt: '說明理由'),
      ],
    );

    await bootApp(tester, api, location: '/courses/c1/live/q1', size: large, settle: false);
    await connectLive(tester, api, activities: [openExamLive]);
    await settle(tester);

    final toggle = find.byKey(const ValueKey('live-toggle-key'));
    expect(toggle, findsOneWidget);
    expect(find.text('顯示正確答案'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('vote-bars')), matching: find.byIcon(AppIcons.circleCheck)), findsNothing);
    expect(find.byKey(const ValueKey('correct-rate')), findsNothing);
    expect(find.descendant(of: find.byKey(const ValueKey('resp-r1')), matching: find.byIcon(AppIcons.circleCheck)), findsNothing);

    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(find.text('隱藏正確答案'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('vote-bars')), matching: find.byIcon(AppIcons.circleCheck)), findsOneWidget);
    expect(find.byKey(const ValueKey('correct-rate')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('resp-r1')), matching: find.byIcon(AppIcons.circleCheck)), findsOneWidget);

    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(find.text('顯示正確答案'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('vote-bars')), matching: find.byIcon(AppIcons.circleCheck)), findsNothing);

    // Reveal again, then reopen on a new run: toggle resets back to off.
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(find.text('隱藏正確答案'), findsOneWidget);
    api.live.last.push('activity.opened', seq: 2, data: {...openExamLive, 'run_no': 2});
    await settle(tester);
    expect(find.text('顯示正確答案'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('vote-bars')), matching: find.byIcon(AppIcons.circleCheck)), findsNothing);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('closed exam shows correct marks normally without the open-exam toggle', (tester) async {
    final api = await signedInApi({
      ...activityRoutes(
        list: [activityRow(status: 'closed')],
        activity: examJson(status: 'closed'),
        stats: {
          'answered_count': 2,
          'roster_count': 30,
          'items': [
            {
              'item_id': 'i1',
              'type': 'single',
              'answered_count': 2,
              'option_counts': {'i1a': 2, 'i1b': 0},
              'correct_count': 2,
              'answered_user_ids': ['s1', 's2'],
            },
          ],
        },
        responses: [
          responseJson('r1', options: ['i1a'], correct: true),
        ],
      ),
      'GET /activities/q1/windows': (o) async =>
          json({'general_ended_at': null, 'extensions': <Object>[], 'makeup_open': false, 'makeup_now': <Object>[]}),
      'GET /activities/q1/exam-stats': (o) async => json(examStatsJson()),
    });
    await bootApp(tester, api, location: '/courses/c1/live/q1', size: large, settle: false);
    await connectLive(tester, api);
    await settle(tester);
    expect(find.byKey(const ValueKey('live-toggle-key')), findsNothing);
    expect(find.descendant(of: find.byKey(const ValueKey('vote-bars')), matching: find.byIcon(AppIcons.circleCheck)), findsOneWidget);
    expect(find.byKey(const ValueKey('correct-rate')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('resp-r1')), matching: find.byIcon(AppIcons.circleCheck)), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('compact 390x844: open single choice shows status row, chart in first screen, stop in bottom bar, rest in More sheet', (
    tester,
  ) async {
    final options = [
      optionJson('o1', '2', correct: true),
      optionJson('o2', '3', correct: false),
      optionJson('o3', '4', correct: false),
      optionJson('o4', '5', correct: false),
    ];
    final item = itemJson(options: options);
    final activity = {
      ...activityJson(status: 'open'),
      'items': [item],
    };
    var allowRevise = false;
    var revealed = false;
    var showNames = false;
    final patches = <Map<String, dynamic>>[];
    final api = await staffApi({
      'PATCH /activities/q1/live': (o) async {
        final b = bodyOf(o);
        patches.add(b);
        if (b['allow_revise'] is bool) allowRevise = b['allow_revise'] as bool;
        if (b['revealed'] is bool) revealed = b['revealed'] as bool;
        if (b['show_names'] is bool) showNames = b['show_names'] as bool;
        return json({
          'activity_id': 'q1',
          'run_no': 1,
          'phase': 'open',
          'opened_at': 0,
          'ends_at': DateTime.now().millisecondsSinceEpoch + 120000,
          'allow_revise': allowRevise,
          'revealed': revealed,
          'show_names': showNames,
        });
      },
    }, activity: activity);
    await bootApp(tester, api, location: '/courses/c1/live', size: const Size(390, 844), settle: false);
    await connectLive(
      tester,
      api,
      activities: [
        liveActivity(withKey: true, answered: 3, items: [item]),
      ],
    );
    api.live.last.push(
      'stats.update',
      seq: 2,
      data: {
        'activity_id': 'q1',
        'run_no': 1,
        'answered_count': 3,
        'roster_count': 30,
        'items': [
          {
            'item_id': 'i1',
            'type': 'single',
            'answered_count': 3,
            'option_counts': {'o1': 2, 'o2': 1, 'o3': 0, 'o4': 0},
            'correct_count': 2,
            'answered_user_ids': ['s1', 's2', 's3'],
          },
        ],
      },
    );
    await tester.pumpAndSettle();

    // Status, countdown and answered count sit in one compact row at the top.
    final phaseRect = tester.getRect(find.byKey(const ValueKey('live-phase')));
    final cdRect = tester.getRect(find.byKey(const ValueKey('countdown')));
    final countRect = tester.getRect(find.byKey(const ValueKey('answered-count')));
    expect((phaseRect.center.dy - cdRect.center.dy).abs(), lessThan(20));
    expect((phaseRect.center.dy - countRect.center.dy).abs(), lessThan(20));

    // Chart is within the first screen above the pinned bottom bar; stop and More sit in the bottom bar.
    final chartRect = tester.getRect(find.byKey(const ValueKey('vote-bars')));
    final barRect = tester.getRect(find.byKey(const ValueKey('live-bottom-bar')));
    final stopRect = tester.getRect(find.byKey(const ValueKey('live-stop')));
    expect(chartRect.top, greaterThanOrEqualTo(0));
    expect(chartRect.bottom, lessThanOrEqualTo(barRect.top));
    expect(barRect.bottom, lessThanOrEqualTo(844));
    expect(stopRect.top, greaterThanOrEqualTo(barRect.top));
    expect(stopRect.bottom, lessThanOrEqualTo(barRect.bottom));
    expect(find.byKey(const ValueKey('live-more')), findsOneWidget);

    // Secondary controls are tucked behind More until opened.
    expect(find.byKey(const ValueKey('live-extend-30')), findsNothing);
    expect(find.byKey(const ValueKey('live-allow-revise')), findsNothing);
    expect(find.byKey(const ValueKey('live-reveal')), findsNothing);
    expect(find.byKey(const ValueKey('live-show-names')), findsNothing);
    expect(find.byKey(const ValueKey('live-projector')), findsNothing);
    expect(find.byKey(const ValueKey('live-draw')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('live-more')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('live-more-sheet')), findsOneWidget);
    expect(find.byKey(const ValueKey('live-extend-30')), findsOneWidget);
    expect(find.byKey(const ValueKey('live-extend-60')), findsOneWidget);
    expect(find.byKey(const ValueKey('live-allow-revise')), findsOneWidget);
    expect(find.byKey(const ValueKey('live-reveal')), findsOneWidget);
    expect(find.byKey(const ValueKey('live-show-names')), findsOneWidget);
    expect(find.byKey(const ValueKey('live-projector')), findsOneWidget);
    expect(find.byKey(const ValueKey('live-draw')), findsOneWidget);

    // Controls work inside the sheet and toggle chips update live while the sheet stays open.
    await tester.tap(find.byKey(const ValueKey('live-extend-30')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('live-allow-revise')));
    await tester.pumpAndSettle();
    expect(tester.widget<UChip>(find.byKey(const ValueKey('live-allow-revise'))).selected, isTrue);
    await tester.tap(find.byKey(const ValueKey('live-reveal')));
    await tester.pumpAndSettle();
    expect(tester.widget<UChip>(find.byKey(const ValueKey('live-reveal'))).selected, isTrue);
    await tester.tap(find.byKey(const ValueKey('live-show-names')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    expect(tester.widget<UChip>(find.byKey(const ValueKey('live-show-names'))).selected, isTrue);
    expect(patches, [
      {'extend_sec': 30},
      {'allow_revise': true},
      {'revealed': true},
      {'show_names': true},
    ]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('compact 390x844: closed question puts reopen in bottom bar and other controls in More sheet', (tester) async {
    final api = await staffApi(const {}, activity: activityJson(status: 'closed'));
    await bootApp(tester, api, location: '/courses/c1/live/q1', size: const Size(390, 844), settle: false);
    await connectLive(tester, api);
    await settle(tester);

    final barRect = tester.getRect(find.byKey(const ValueKey('live-bottom-bar')));
    final reopenRect = tester.getRect(find.byKey(const ValueKey('live-reopen')));
    expect(reopenRect.top, greaterThanOrEqualTo(barRect.top));
    expect(reopenRect.bottom, lessThanOrEqualTo(barRect.bottom));
    expect(find.byKey(const ValueKey('live-review')), findsNothing);
    expect(find.byKey(const ValueKey('live-reset')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('live-more')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('live-review')), findsOneWidget);
    expect(find.byKey(const ValueKey('live-export')), findsOneWidget);
    expect(find.byKey(const ValueKey('live-reset')), findsOneWidget);
    expect(find.byKey(const ValueKey('live-reveal')), findsOneWidget);
    expect(find.byKey(const ValueKey('live-show-names')), findsOneWidget);
    expect(find.byKey(const ValueKey('live-draw')), findsOneWidget);
    expect(find.byKey(const ValueKey('live-projector')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('compact: no overflow at text scale 1.3 and at 320 px width', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    for (final viewport in const [Size(390, 844), Size(320, 844)]) {
      final api = await staffApi(const {});
      await bootApp(tester, api, location: '/courses/c1/live', size: viewport, settle: false);
      await connectLive(tester, api, activities: [liveActivity(withKey: true, answered: 3)]);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('vote-bars')), findsOneWidget);
      expect(find.byKey(const ValueKey('live-stop')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('live-more')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('live-more-sheet')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('wide screens cap stretched primary button to 360 px while phones keep full width', (tester) async {
    final wideApi = await staffApi(const {});
    await bootApp(tester, wideApi, location: '/courses/c1/live', size: large, settle: false);
    await connectLive(tester, wideApi);
    final wideBtn = tester.getRect(find.byKey(const ValueKey('quick-question')));
    final wideHeading = tester.getRect(find.byKey(const ValueKey('nothing-playing')));
    expect(wideBtn.width, lessThanOrEqualTo(360));
    expect(wideBtn.left, closeTo(wideHeading.left, 1));
    await tester.pumpWidget(const SizedBox());

    final phoneApi = await staffApi(const {});
    await bootApp(tester, phoneApi, location: '/courses/c1/live', size: const Size(500, 844), settle: false);
    await connectLive(tester, phoneApi);
    final phoneBtn = tester.getRect(find.byKey(const ValueKey('quick-question')));
    expect(phoneBtn.width, closeTo(500 - 32, 1));
    await tester.pumpWidget(const SizedBox());
  });
}
