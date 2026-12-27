import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/realtime/live_socket.dart';
import 'package:unicou_app/core/realtime/live_state.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';

const large = Size(1280, 900);

Future<FakeApi> staffApi(Routes extra, {Map<String, dynamic>? activity, List<Map<String, dynamic>> responses = const []}) => signedInApi({
  ...activityRoutes(
    list: [activityRow()],
    activity: activity ?? activityJson(status: 'open'),
    responses: responses,
  ),
  ...extra,
});

Future<void> tapKey(WidgetTester tester, String key) async {
  await tester.ensureVisible(find.byKey(ValueKey(key)));
  await tester.tap(find.byKey(ValueKey(key)));
  await tester.pumpAndSettle();
}

Future<void> frames(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Map<String, Object?> drawJson({String id = 'd1', bool you = false}) => {
  'draw_id': id,
  'scope': 'all',
  'activity_id': null,
  'requested': 1,
  'pool_size': 30,
  'drawn_at': 0,
  'users': [
    {'user_id': 's7', 'display_name': '學生庚', 'seat_no': 7},
  ],
  'groups': <Object>[],
  if (you) 'you': true,
};

Map<String, dynamic> closedActivity() => activityJson(status: 'closed');

void main() {
  testWidgets('quick question: one tap creates and opens it, then the console (T-QST-07)', (tester) async {
    Map<String, dynamic>? sent;
    final api = await staffApi({
      'POST /courses/c1/quick': (o) async {
        sent = bodyOf(o);
        return json({...activityJson(id: 'q9', status: 'open'), 'kind': 'quick'}, 201);
      },
      'GET /activities/q9': (o) async => json({...activityJson(id: 'q9', status: 'open'), 'kind': 'quick'}),
      'GET /activities/q9/stats': (o) async => json({'source': 'live', 'phase': 'open', 'stats': statsJson()}),
      'GET /activities/q9/responses': (o) async =>
          json({'source': 'live', 'phase': 'open', 'anonymous': false, 'results': <Object>[], 'next_cursor': null}),
    });
    final c = await bootApp(tester, api, location: '/courses/c1/live', settle: false);
    await connectLive(tester, api);
    await tapKey(tester, 'quick-question');
    expect(find.text('多選題（A–D）'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('quick-multi')));
    await tester.pumpAndSettle();
    // The key is asked for right away (optional): pick A and C, then start.
    expect(find.byKey(const ValueKey('quick-key-dialog')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('quick-key-A')));
    await tester.tap(find.byKey(const ValueKey('quick-key-C')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('quick-key-confirm')));
    await frames(tester);
    expect(sent, {
      'type': 'multi',
      'correct': ['A', 'C'],
    });
    expect(api.calls('POST', '/courses/c1/quick').single.headers['Idempotency-Key'], isA<String>());
    expect(currentPath(c), '/courses/c1/live/q9');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('live-kind')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('quick question: the key can be skipped; cancelling the key dialog creates nothing', (tester) async {
    final sent = <Map<String, dynamic>>[];
    final api = await staffApi({
      'POST /courses/c1/quick': (o) async {
        sent.add(bodyOf(o));
        return json({...activityJson(id: 'q9', status: 'open'), 'kind': 'quick'}, 201);
      },
      'GET /activities/q9': (o) async => json({...activityJson(id: 'q9', status: 'open'), 'kind': 'quick'}),
      'GET /activities/q9/stats': (o) async => json({'source': 'live', 'phase': 'open', 'stats': statsJson()}),
      'GET /activities/q9/responses': (o) async =>
          json({'source': 'live', 'phase': 'open', 'anonymous': false, 'results': <Object>[], 'next_cursor': null}),
    });
    await bootApp(tester, api, location: '/courses/c1/live', settle: false);
    await connectLive(tester, api);
    await tapKey(tester, 'quick-question');
    await tester.tap(find.byKey(const ValueKey('quick-single')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(sent, isEmpty);

    await tapKey(tester, 'quick-question');
    await tester.tap(find.byKey(const ValueKey('quick-single')));
    await tester.pumpAndSettle();
    // Single choice: picking another letter replaces the first.
    await tester.tap(find.byKey(const ValueKey('quick-key-A')));
    await tester.tap(find.byKey(const ValueKey('quick-key-B')));
    await tester.pump();
    expect(tester.widget<UChip>(find.byKey(const ValueKey('quick-key-A'))).selected, isFalse);
    expect(find.text('稍後設定'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('quick-key-skip')));
    await frames(tester);
    expect(sent, [
      {'type': 'single'},
    ]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('quick question: revealing asks for the key; it can be changed afterwards', (tester) async {
    final patches = <Map<String, dynamic>>[];
    var revealed = false;
    var key = <String>[];
    Map<String, dynamic> quickJson() => {
      ...activityJson(status: 'open', withKey: false, revealed: revealed),
      'kind': 'quick',
      'items': [
        itemJson(
          options: [
            for (final l in ['A', 'B', 'C', 'D']) optionJson('o$l', l, correct: key.contains(l)),
          ],
        ),
      ],
    };
    final api = await signedInApi({
      ...activityRoutes(list: [activityRow()], activity: quickJson()),
      'GET /activities/q1': (o) async => json(quickJson()),
      'PATCH /activities/q1/live': (o) async {
        final b = bodyOf(o);
        patches.add(b);
        revealed = b['revealed'] as bool? ?? revealed;
        if (b.containsKey('correct')) key = [...(b['correct'] as List).cast<String>()];
        return json({
          'activity_id': 'q1',
          'run_no': 1,
          'phase': 'open',
          'opened_at': 0,
          'ends_at': null,
          'allow_revise': false,
          'revealed': revealed,
          'show_names': false,
        });
      },
    });
    await bootApp(tester, api, location: '/courses/c1/live', size: large, settle: false);
    await connectLive(
      tester,
      api,
      activities: [
        {...liveActivity(kind: 'quick'), 'ends_at': null},
      ],
    );
    expect(find.byKey(const ValueKey('live-change-key')), findsNothing);
    // Untimed: no "extend" buttons (they would start a countdown instead).
    expect(find.byKey(const ValueKey('live-extend-30')), findsNothing);
    expect(find.byKey(const ValueKey('live-extend-60')), findsNothing);
    // Letter-only options: each letter once (the chart), no "A A".
    expect(find.text('A'), findsOneWidget);

    await tapKey(tester, 'live-reveal');
    expect(find.byKey(const ValueKey('quick-key-dialog')), findsOneWidget);
    expect(find.byKey(const ValueKey('quick-key-skip')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('quick-key-B')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('quick-key-confirm')));
    await tester.pumpAndSettle();
    expect(patches.last, {
      'correct': ['B'],
      'revealed': true,
    });

    // Change it: the dialog starts from the current key; only the key is sent.
    await tapKey(tester, 'live-change-key');
    expect(tester.widget<UChip>(find.byKey(const ValueKey('quick-key-B'))).selected, isTrue);
    await tester.tap(find.byKey(const ValueKey('quick-key-C')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('quick-key-confirm')));
    await tester.pumpAndSettle();
    expect(patches.last, {
      'correct': ['C'],
    });

    // With a key, the chip is a plain on/off: hiding and revealing again ask nothing.
    await tapKey(tester, 'live-reveal');
    expect(find.byKey(const ValueKey('quick-key-dialog')), findsNothing);
    expect(patches.last, {'revealed': false});
    await tapKey(tester, 'live-reveal');
    expect(find.byKey(const ValueKey('quick-key-dialog')), findsNothing);
    expect(patches.last, {'revealed': true});
    // Revealing loads the peer-instruction report; let its request timer fire before disposing.
    await tester.pump(Duration.zero);
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('console: each option once (in the chart), not again under the question', (tester) async {
    final api = await staffApi({});
    await bootApp(tester, api, location: '/courses/c1/live', size: large, settle: false);
    await connectLive(tester, api, activities: [liveActivity(withKey: true)]);
    expect(find.byKey(const ValueKey('live-prompt')), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('question-0')), matching: find.byType(URow)), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('group activity: the console counts groups and names the answering group (T-QST-09)', (tester) async {
    final api = await staffApi(
      {
        'GET /activities/q1/stats': (o) async => json({
          'source': 'live',
          'phase': 'open',
          'stats': {...statsJson(o1: 1, o2: 1, roster: 5), 'answered_count': 2},
        }),
      },
      activity: {
        ...activityJson(status: 'open'),
        'answer_mode': 'group',
      },
      responses: [
        {...responseJson('r1'), 'group_id': 'g1', 'group_name': '第一組'},
      ],
    );
    await bootApp(tester, api, location: '/courses/c1/live', size: large, settle: false);
    await connectLive(tester, api, activities: [liveActivity(withKey: true, answerMode: 'group')]);
    expect(find.text('已作答 2 / 5 組'), findsOneWidget);
    expect(find.text('第一組 · 學生甲'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('image answers appear in the answer list with their note (T-QST-08)', (tester) async {
    final api = await staffApi(
      {'GET /files/f1?t=x': (o) async => FakeResponse(200, null, {}, Uint8List(1))},
      activity: {
        ...activityJson(status: 'open'),
        'items': [setItemJson('i1', type: 'image')],
      },
      responses: [
        {
          ...responseJson('r1'),
          'answer': {'file_id': 'f1', 'note': '我的草圖', 'file_url': '/api/v1/files/f1?t=x'},
        },
      ],
    );
    await bootApp(tester, api, location: '/courses/c1/live', size: large, settle: false);
    await connectLive(
      tester,
      api,
      activities: [
        liveActivity(items: [setItemJson('i1', type: 'image')]),
      ],
    );
    expect(find.byKey(const ValueKey('resp-image-r1')), findsOneWidget);
    expect(find.text('我的草圖'), findsOneWidget);
    // The signed URL from the list is used directly (no extra download-url request).
    expect([for (final r in api.requests) r.path].where((p) => p.startsWith('/files/f1')), hasLength(1));
    expect(api.calls('POST', '/uploads/f1/download-url'), isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('question set: every item and its chart in the console', (tester) async {
    final api = await staffApi(
      {},
      activity: {
        ...activityJson(status: 'open'),
        'kind': 'set',
        'items': [setItemJson('a1', prompt: '第一題'), setItemJson('a2', type: 'text', prompt: '第二題')],
      },
    );
    await bootApp(tester, api, location: '/courses/c1/live', size: large, settle: false);
    await connectLive(
      tester,
      api,
      activities: [
        liveActivity(
          kind: 'set',
          items: [
            setItemJson('a1'),
            setItemJson('a2', type: 'text'),
          ],
        ),
      ],
    );
    expect(find.text('第一題'), findsOneWidget);
    expect(find.text('第二題'), findsOneWidget);
    expect(find.text('題組 · 2 題'), findsOneWidget);
    expect(find.byKey(const ValueKey('chart-1')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('closed: clear records → a new run ready to play (T-LIVE-13)', (tester) async {
    final api = await staffApi({
      'POST /activities/q1/reset': (o) async => json({...activityJson(status: 'ready'), 'run_no': 2}),
    }, activity: closedActivity());
    await bootApp(tester, api, location: '/courses/c1/live/q1', settle: false);
    await connectLive(tester, api);
    await tapKey(tester, 'live-more');
    expect(find.byKey(const ValueKey('live-review')), findsOneWidget);
    // Not beside review / export: a red text button of its own.
    expect(find.byKey(const ValueKey('live-export')), findsOneWidget);
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('live-reset'))).dy,
      greaterThan(tester.getBottomLeft(find.byKey(const ValueKey('live-export'))).dy),
    );
    await tapKey(tester, 'live-reset');
    expect(find.text('清除後，此題可再次啟用作答；先前紀錄仍可於檢討頁面查看。確定要清除紀錄嗎？'), findsOneWidget);
    await tester.tap(find.text('清除紀錄').last);
    await tester.pumpAndSettle();
    expect(api.calls('POST', '/activities/q1/reset'), hasLength(1));
    expect(find.text('已清除紀錄，此題可再次啟用'), findsOneWidget);
    expect(find.byKey(const ValueKey('live-reset')), findsNothing);
    expect(find.descendant(of: find.byKey(const ValueKey('live-reopen')), matching: find.text('開放作答')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('export one activity: queue, wait for the job, download (T-LIVE-12)', (tester) async {
    var status = 'queued';
    final job = {'id': 'e1', 'kind': 'activity_result', 'format': 'xlsx', 'created_at': 0, 'file_name': '題目結果.xlsx'};
    final api = await staffApi({
      'POST /activities/q1/export': (o) async => json({...job, 'status': 'queued'}, 202),
      'GET /courses/c1/exports': (o) async => json({
        'results': [
          {...job, 'status': status},
        ],
        'next_cursor': null,
      }),
      'GET /exports/e1/download': (o) async => FakeResponse(200, null, const {}, Uint8List.fromList([1, 2, 3])),
    }, activity: closedActivity());
    await bootApp(tester, api, location: '/courses/c1/live/q1', settle: false);
    await connectLive(tester, api);
    await tapKey(tester, 'live-more');
    await tapKey(tester, 'live-export');
    await tester.tap(find.text('XLSX'));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('export-start')));
    await frames(tester);
    expect(bodyOf(api.calls('POST', '/activities/q1/export').single), {'format': 'xlsx'});
    expect(find.text('排隊中'), findsOneWidget);
    status = 'done';
    // The server tells the requester when the job is done (no 3 second poll any more, docs/02-SDD.md 9.4.6).
    api.live.last.push('course.changed', data: {'course_id': 'c1', 'scope': 'exports', 'id': 'e1'});
    await tester.pumpAndSettle();
    expect(api.saved.single.name, '題目結果.xlsx');
    expect(find.byKey(const ValueKey('export-download')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('settled: a key shown from the phone remote reaches the console; its own reveal is not read again', (tester) async {
    var revealed = false;
    late final FakeApi api;
    void hint() => api.live.last.push('course.changed', data: {'course_id': 'c1', 'scope': 'activities', 'id': 'q1'});
    api = await staffApi({
      'GET /activities/q1': (o) async => json({...closedActivity(), 'revealed': revealed}),
      'PATCH /activities/q1/live': (o) async {
        revealed = bodyOf(o)['revealed'] as bool;
        hint(); // the server tells before it answers
        await Future<void>.delayed(const Duration(milliseconds: 20));
        return json({'activity_id': 'q1', 'phase': 'closed', 'revealed': revealed, 'show_names': false, 'allow_revise': false});
      },
    });
    await bootApp(tester, api, location: '/courses/c1/live/q1', settle: false);
    await connectLive(tester, api);
    await tapKey(tester, 'live-more');
    bool shown() => tester.widget<UChip>(find.byKey(const ValueKey('live-reveal'))).selected;
    final reads = api.calls('GET', '/activities/q1').length;
    expect(shown(), isFalse);
    revealed = true;
    hint();
    await tester.pumpAndSettle();
    expect(shown(), isTrue);
    expect(api.calls('GET', '/activities/q1'), hasLength(reads + 1));
    await tapKey(tester, 'live-reveal');
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(shown(), isFalse);
    expect(api.calls('PATCH', '/activities/q1/live'), hasLength(1));
    expect(api.calls('GET', '/activities/q1'), hasLength(reads + 1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('settled quick question: its key given on the phone remote brings the new marks and counts', (tester) async {
    final api = await staffApi(const {}, activity: {...closedActivity(), 'kind': 'quick'});
    await bootApp(tester, api, location: '/courses/c1/live/q1', settle: false);
    await connectLive(tester, api);
    final reads = [
      for (final p in const ['', '/stats', '/responses']) api.calls('GET', '/activities/q1$p').length,
    ];
    api.live.last.push('course.changed', data: {'course_id': 'c1', 'scope': 'activities', 'id': 'q1'});
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(
      [
        for (final p in const ['', '/stats', '/responses']) api.calls('GET', '/activities/q1$p').length,
      ],
      [for (final n in reads) n + 1],
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('draw from the console: the reveal shows once even when the event follows (T-INT-01)', (tester) async {
    Map<String, dynamic>? sent;
    final api = await staffApi({
      'POST /courses/c1/draws': (o) async {
        sent = bodyOf(o);
        return json(drawJson());
      },
    });
    await bootApp(tester, api, location: '/courses/c1/live', settle: false);
    await connectLive(tester, api, activities: [liveActivity(withKey: true)]);
    await tapKey(tester, 'live-more');
    await tapKey(tester, 'live-draw');
    await tapKey(tester, 'draw-count-plus');
    expect(find.text('抽 2 人'), findsOneWidget);
    await tester.tap(find.text('已作答者'));
    await tester.pumpAndSettle();
    await tapKey(tester, 'draw-go');
    expect(sent, {'scope': 'answered', 'count': 2, 'activity_id': 'q1'});
    expect(find.text('學生庚'), findsOneWidget);
    expect(find.byKey(const ValueKey('draw-you')), findsNothing);
    api.live.last.push('draw.result', seq: 5, data: drawJson());
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('draw-reveal')), findsOneWidget);
    await tapKey(tester, 'draw-close');
    expect(find.byKey(const ValueKey('draw-reveal')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('draw among those who answered "Other" (T-QST-13): sends the item, not an option', (tester) async {
    Map<String, dynamic>? sent;
    final other = {...itemJson(withKey: false), 'allow_other': true};
    final api = await staffApi(
      {
        'POST /courses/c1/draws': (o) async {
          sent = bodyOf(o);
          return json(drawJson());
        },
      },
      activity: {
        ...activityJson(status: 'open'),
        'items': [other],
      },
    );
    await bootApp(tester, api, location: '/courses/c1/live', settle: false);
    await connectLive(
      tester,
      api,
      activities: [
        liveActivity(items: [other]),
      ],
    );
    await tapKey(tester, 'live-more');
    await tapKey(tester, 'live-draw');
    await tester.tap(find.text('選擇特定選項的學生'));
    await tester.pumpAndSettle();
    await tapKey(tester, 'draw-option');
    await tester.tap(find.text('其他').last);
    await tester.pumpAndSettle();
    await tapKey(tester, 'draw-go');
    expect(sent, {'scope': 'option', 'count': 1, 'activity_id': 'q1', 'other_item_id': 'i1'});
    await tapKey(tester, 'draw-close');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('draw: the pushed result arriving before the response is revealed once, and stays', (tester) async {
    late FakeApi api;
    api = await staffApi({
      'POST /courses/c1/draws': (o) async {
        // The DO pushes draw.result before the HTTP response reaches the client.
        api.live.last.push('draw.result', seq: 5, data: drawJson());
        await Future<void>.delayed(const Duration(milliseconds: 50));
        return json(drawJson());
      },
    });
    await bootApp(tester, api, location: '/courses/c1/live', settle: false);
    await connectLive(tester, api, activities: [liveActivity(withKey: true)]);
    await tapKey(tester, 'live-more');
    await tapKey(tester, 'live-draw');
    await tester.tap(find.byKey(const ValueKey('draw-go')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('draw-reveal')), findsOneWidget);
    expect(find.byKey(const ValueKey('draw-go')), findsNothing, reason: 'the draw dialog closed, the reveal did not');
    expect(find.text('學生庚'), findsOneWidget);
    await tapKey(tester, 'draw-close');
    expect(find.byKey(const ValueKey('draw-reveal')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('draw errors show in the dialog (empty pool)', (tester) async {
    final api = await staffApi({'POST /courses/c1/draws': (o) async => FakeResponse.error(409, 'draw.errEmptyPool')});
    await bootApp(tester, api, location: '/courses/c1/live', settle: false);
    await connectLive(tester, api);
    await tapKey(tester, 'draw-open');
    await tapKey(tester, 'draw-go');
    expect(find.text('沒有可以抽的學生'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  group('reducer', () {
    LiveEnvelope env(String type, Map<String, Object?> data) => LiveEnvelope(type: type, seq: 1, ts: 0, data: data);

    test('snapshot carries kind, answer mode and my group; submission.accepted bumps the rev', () {
      var s = reduceLive(
        const LiveState(),
        env('snapshot', {
          'activities': [
            liveActivity(kind: 'set', answerMode: 'group', group: {'group_id': 'g1', 'group_name': 'A'}),
          ],
        }),
      );
      final a = s.activities['q1']!;
      expect(a.isSet, isTrue);
      expect(a.isGroup, isTrue);
      expect(a.group, {'group_id': 'g1', 'group_name': 'A'});
      s = reduceLive(s, env('submission.accepted', {'activity_id': 'q1', 'submission_id': 'x', 'rev': 3}));
      expect(s.activities['q1']!.submissionRev, 3);
      s = reduceLive(s, env('activity.reset', {'activity_id': 'q1', 'run_no': 2}));
      expect(s.activities['q1']!.submissionRev, 0);
      expect(s.activities['q1']!.runNo, 2);
    });

    test('draw.result is kept with a serial per event', () {
      var s = reduceLive(const LiveState(), env('draw.result', drawJson(you: true)));
      expect(s.lastDraw!.drawId, 'd1');
      expect(s.lastDraw!.data['you'], true);
      s = reduceLive(s, env('draw.result', drawJson(id: 'd2')));
      expect(s.lastDraw!.serial, 2);
    });
  });
}
