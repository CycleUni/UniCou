import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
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
    expect(find.text('尚無可開放作答的題目。請至「題目」（手機版在「管理」＞「題目」）新增題目。'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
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

    final toggle = find.byKey(const ValueKey('live-toggle-exam-key'));
    expect(toggle, findsOneWidget);
    expect(find.text('顯示正解'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('vote-bars')), matching: find.byIcon(AppIcons.circleCheck)), findsNothing);
    expect(find.byKey(const ValueKey('correct-rate')), findsNothing);
    expect(find.descendant(of: find.byKey(const ValueKey('resp-r1')), matching: find.byIcon(AppIcons.circleCheck)), findsNothing);

    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(find.text('隱藏正解'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('vote-bars')), matching: find.byIcon(AppIcons.circleCheck)), findsOneWidget);
    expect(find.byKey(const ValueKey('correct-rate')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('resp-r1')), matching: find.byIcon(AppIcons.circleCheck)), findsOneWidget);

    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(find.text('顯示正解'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('vote-bars')), matching: find.byIcon(AppIcons.circleCheck)), findsNothing);

    // Reveal again, then reopen on a new run: toggle resets back to off.
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(find.text('隱藏正解'), findsOneWidget);
    api.live.last.push('activity.opened', seq: 2, data: {...openExamLive, 'run_no': 2});
    await settle(tester);
    expect(find.text('顯示正解'), findsOneWidget);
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
    expect(find.byKey(const ValueKey('live-toggle-exam-key')), findsNothing);
    expect(find.descendant(of: find.byKey(const ValueKey('vote-bars')), matching: find.byIcon(AppIcons.circleCheck)), findsOneWidget);
    expect(find.byKey(const ValueKey('correct-rate')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('resp-r1')), matching: find.byIcon(AppIcons.circleCheck)), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
