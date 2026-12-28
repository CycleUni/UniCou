import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/config/app_config.dart';
import 'package:unicou_app/features/activities/activity_models.dart';
import 'package:unicou_app/features/outbox/pending_send.dart';
import 'package:unicou_app/features/question_types/ordering.dart';
import 'package:unicou_app/features/question_types/ordering_results.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../../helpers/pump.dart';

const _cards = [
  {'id': 'c', 'text': '加鹽'},
  {'id': 'a', 'text': '燒水'},
  {'id': 'd', 'text': '起鍋'},
  {'id': 'b', 'text': '下麵'},
];

const _key = {
  'steps': [
    {'id': 'a', 'text': '燒水'},
    {'id': 'b', 'text': '下麵'},
    {'id': 'c', 'text': '加鹽'},
    {'id': 'd', 'text': '起鍋'},
  ],
  'interchangeable': [1, 2],
  'shown': ['c', 'a', 'd', 'b'],
};

Map<String, dynamic> _item({bool withKey = false}) => {
  'id': 'i1',
  'type': 'ordering',
  'prompt': '煮麵的步驟',
  'max_chars': 1000,
  'require_image': false,
  'media_file_id': null,
  'options': <Object>[],
  'cards': _cards,
  if (withKey) 'ordering': _key,
};

Map<String, dynamic> _stats({bool diagnosed = true}) => {
  'answered_count': 4,
  'roster_count': 30,
  'items': [
    {
      'item_id': 'i1',
      'type': 'ordering',
      'answered_count': 4,
      'option_counts': <String, int>{},
      'correct_count': null,
      if (diagnosed)
        'ordering': {
          'count': 4,
          'steps': [
            for (final (id, n) in [('a', 4), ('b', 4), ('c', 4), ('d', 2)])
              {'id': id, 'correct_count': n, 'unsure_count': id == 'd' ? 3 : 0},
          ],
          'reversed_pairs': [
            {'first_id': 'c', 'second_id': 'd', 'count': 2},
          ],
          'distance': {'zero': 2, 'one_two': 2, 'three_plus': 0},
          'partial_credit_avg': 0.9,
        },
    },
  ],
};

Future<void> _student(WidgetTester tester, List<Map<String, dynamic>> sent) async {
  final api = await signedInApi({
    ...activityRoutes(role: 'student'),
    'GET /activities/q1/my-response': (o) async => json({'source': 'live', 'phase': 'open', 'run_no': 1, 'results': <Object>[]}),
    'POST /activities/q1/responses': (o) async {
      sent.add(bodyOf(o));
      return json({'response_id': 'r1', 'rev': 1, 'accepted_at': 1, 'ends_at': null, 'revise_allowed': false});
    },
  }, me: meJson(id: 's1', role: 'student'));
  await bootApp(tester, api, location: '/courses/c1/live', size: const Size(360, 1600), settle: false);
  await connectLive(
    tester,
    api,
    activities: [
      liveActivity(items: [_item()]),
    ],
  );
  await tester.pumpAndSettle();
}

List<String> _shownTexts(WidgetTester tester) => [
  for (var i = 0; i < 4; i++)
    tester
        .widgetList<Text>(find.descendant(of: find.byKey(ValueKey('order-text-$i')), matching: find.byType(Text), matchRoot: true))
        .map((t) => t.data ?? t.textSpan?.toPlainText() ?? '')
        .join(),
];

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.ensureVisible(find.byKey(ValueKey(key)));
  await tester.tap(find.byKey(ValueKey(key)));
  await tester.pumpAndSettle();
}

void main() {
  test('an order survives the outbox (SDD §22.47) written exactly as the server stores it', () {
    const answer = Answer(order: ['a', 'b', 'c', 'd'], unsure: 'c');
    expect(answer.toJson(), {
      'order': ['a', 'b', 'c', 'd'],
      'unsure': 'c',
    });
    const pending = PendingSend(kind: SendKind.answer, targetId: 'q1', courseId: 'c1', userId: 's1', key: 'k', answers: {'i1': answer});
    final back = PendingSend.fromJson(Map<String, dynamic>.from(pending.toJson()));
    expect(back.answers['i1']!.toJson(), answer.toJson());
    expect(const Answer(order: ['b', 'a']).toJson(), {
      'order': ['b', 'a'],
    });
  });

  test('the editor sends texts and the group, never ids', () {
    final item = ActivityItem.fromJson(_item(withKey: true));
    expect(item.toInput()['ordering'], {
      'steps': [
        {'text': '燒水'},
        {'text': '下麵'},
        {'text': '加鹽'},
        {'text': '起鍋'},
      ],
      'interchangeable': [1, 2],
    });
    expect(moveCard(['a', 'b', 'c'], 2, 0), ['c', 'a', 'b']);
  });

  testWidgets('a student on a phone sorts with the buttons, marks a doubt and sends only ids', (tester) async {
    final sent = <Map<String, dynamic>>[];
    await _student(tester, sent);
    expect(_shownTexts(tester), ['加鹽', '燒水', '起鍋', '下麵']);
    expect(find.byKey(const ValueKey('order-key')), findsNothing);
    // Nothing moved yet, a doubt marked or not: nothing to send (SDD §22.59.2).
    await _tap(tester, 'submit-answer');
    await _tap(tester, 'order-unsure-0');
    await _tap(tester, 'submit-answer');
    expect(sent, isEmpty);

    await _tap(tester, 'order-up-1'); // boil water, add salt, remove from pot, add noodles
    await _tap(tester, 'order-up-3'); // boil water, add salt, add noodles, remove from pot
    expect(_shownTexts(tester), ['燒水', '加鹽', '下麵', '起鍋']);
    await _tap(tester, 'order-unsure-2');
    expect(tester.widget<UIconButton>(find.byKey(const ValueKey('order-up-2'))).tooltip, '把「下麵」上移');
    await _tap(tester, 'submit-answer');
    expect(sent.single['answer'], {
      'order': ['a', 'c', 'b', 'd'],
      'unsure': 'b',
    });
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a card can be dragged by its handle', (tester) async {
    await _student(tester, []);
    final handle = find.descendant(of: find.byKey(const ValueKey('order-card-c')), matching: find.byType(ReorderableDragStartListener));
    final first = tester.getCenter(find.byKey(const ValueKey('order-card-c'))).dy;
    final second = tester.getCenter(find.byKey(const ValueKey('order-card-a'))).dy;
    final gesture = await tester.startGesture(tester.getCenter(handle));
    await tester.pump(const Duration(milliseconds: 100));
    // Past the next card's middle, in steps, as a finger moves.
    for (var i = 0; i < 12; i++) {
      await gesture.moveBy(Offset(0, (second - first) / 10));
      await tester.pump(const Duration(milliseconds: 100));
    }
    await gesture.up();
    await tester.pumpAndSettle();
    expect(_shownTexts(tester).take(2), ['燒水', '加鹽']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the console shows the three charts once closed, and sorts again with one press', (tester) async {
    var run = 1;
    final calls = <String>[];
    Map<String, dynamic> activity() => {
      ...activityJson(status: run == 1 ? 'closed' : 'open'),
      'run_no': run,
      'items': [_item(withKey: true)],
    };
    final api = await signedInApi({
      ...activityRoutes(),
      'GET /activities/q1': (o) async => json(activity()),
      'GET /activities/q1/stats': (o) async => json({'source': 'd1', 'phase': 'closed', 'stats': _stats(diagnosed: run == 1)}),
      'POST /activities/q1/reset': (o) async {
        calls.add('reset');
        return json({...activity(), 'status': 'ready'});
      },
      'POST /activities/q1/open': (o) async {
        calls.add('open');
        run = 2;
        return json({'activity_id': 'q1', 'run_no': 2, 'phase': 'open', 'revealed': false, 'allow_revise': false});
      },
    });
    // Without ORDERING_ENABLED the server would refuse the new run: no button for it.
    await bootApp(tester, api, location: '/courses/c1/live/q1', size: const Size(390, 2400));
    expect(find.byKey(const ValueKey('order-chart-reversed')), findsOneWidget);
    expect(find.byKey(const ValueKey('live-rerun-order')), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await bootApp(
      tester,
      api,
      location: '/courses/c1/live/q1',
      size: const Size(390, 2400),
      config: const AppConfig(webAuthMode: 'cookie', orderingEnabled: true),
    );
    for (final chart in ['reversed', 'steps', 'distance']) {
      expect(find.byKey(ValueKey('order-chart-$chart')), findsOneWidget);
    }
    expect(find.text('「3. 加鹽」應排在「4. 起鍋」之前'), findsOneWidget);
    expect(find.textContaining('部分給分預覽：全班平均 90%'), findsOneWidget);

    await _tap(tester, 'live-more');
    await _tap(tester, 'live-rerun-order');
    expect(calls, ['reset', 'open']);
    expect(find.byKey(const ValueKey('order-chart-reversed')), findsNothing);
    expect(find.byKey(const ValueKey('order-after-close')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('sorting again reads the new run once, though the channel tells of it too', (tester) async {
    var run = 1;
    late final FakeApi api;
    api = await signedInApi({
      ...activityRoutes(),
      'GET /activities/q1': (o) async => json({
        ...activityJson(status: run == 1 ? 'closed' : 'open'),
        'run_no': run,
        'items': [_item(withKey: true)],
      }),
      'GET /activities/q1/stats': (o) async => json({'source': 'd1', 'phase': 'closed', 'stats': _stats(diagnosed: run == 1)}),
      'POST /activities/q1/reset': (o) async => json({...activityJson(status: 'ready'), 'status': 'ready'}),
      'POST /activities/q1/open': (o) async {
        run = 2;
        api.live.last.push(
          'activity.opened',
          seq: 9,
          data: {
            ...liveActivity(items: [_item()]),
            'run_no': 2,
          },
        );
        await Future<void>.delayed(const Duration(milliseconds: 60));
        return json({'activity_id': 'q1', 'run_no': 2, 'phase': 'open', 'revealed': false, 'allow_revise': false});
      },
    });
    await bootApp(
      tester,
      api,
      location: '/courses/c1/live/q1',
      size: const Size(390, 2400),
      config: const AppConfig(webAuthMode: 'cookie', orderingEnabled: true),
      settle: false,
    );
    await connectLive(tester, api);
    final before = api.calls('GET', '/activities/q1').length;
    await _tap(tester, 'live-more');
    await _tap(tester, 'live-rerun-order');
    await pumpFrames(tester);
    expect(run, 2);
    expect(api.calls('GET', '/activities/q1'), hasLength(before + 1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a read without a diagnosis is not repeated on every rebuild, only when the phase changes', (tester) async {
    for (final failing in [false, true]) {
      final api = await signedInApi({
        'GET /activities/q1/stats': (o) async => failing
            ? FakeResponse.error(500, 'common.errInternal')
            : json({'source': 'live', 'phase': 'closing', 'stats': _stats(diagnosed: false)}),
      });
      final state = ValueNotifier((closed: true, tick: 0));
      addTearDown(state.dispose);
      final item = ActivityItem.fromJson(_item(withKey: true));
      await pumpApp(
        tester,
        ValueListenableBuilder(
          valueListenable: state,
          builder: (context, s, _) => OrderingResults(
            activityId: 'q1',
            item: item,
            stats: const ItemStats(itemId: 'i1', type: 'ordering', answeredCount: 4),
            closed: s.closed,
            countKey: const ValueKey('count'),
          ),
        ),
        overrides: api.overrides(),
      );
      expect(api.calls('GET', '/activities/q1/stats'), hasLength(1));
      // The console rebuilds on every live message: no new read.
      for (var i = 1; i <= 3; i++) {
        state.value = (closed: true, tick: i);
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 1));
      }
      expect(api.calls('GET', '/activities/q1/stats'), hasLength(1));
      // Opened again and stopped: a new run, read once more.
      state.value = (closed: false, tick: 4);
      await tester.pumpAndSettle();
      state.value = (closed: true, tick: 5);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 1));
      expect(api.calls('GET', '/activities/q1/stats'), hasLength(2));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('the projector keeps the order to itself until the reveal', (tester) async {
    for (final revealed in [false, true]) {
      final api = await signedInApi({
        ...activityRoutes(
          activity: {
            ...activityJson(status: 'closed', revealed: revealed),
            'items': [_item(withKey: true)],
          },
        ),
        'GET /activities/q1/stats': (o) async => json({'source': 'd1', 'phase': 'closed', 'stats': _stats()}),
      });
      await bootApp(tester, api, location: '/courses/c1/live/q1/projector', size: const Size(1280, 720));
      expect(find.byKey(const ValueKey('order-chart-reversed')), revealed ? findsOneWidget : findsNothing);
      expect(find.byKey(const ValueKey('order-after-reveal')), revealed ? findsNothing : findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('editor on a phone: four steps, two of them interchangeable', (tester) async {
    Map<String, dynamic>? sent;
    final api = await signedInApi({
      ...activityRoutes(),
      'POST /courses/c1/activities': (o) async {
        sent = bodyOf(o);
        return json({
          ...activityJson(),
          'items': [_item(withKey: true)],
        });
      },
    });
    await bootApp(
      tester,
      api,
      location: '/courses/c1/activities/new',
      size: const Size(360, 2600),
      config: const AppConfig(webAuthMode: 'cookie', orderingEnabled: true),
    );
    final type = find.descendant(of: find.byKey(const ValueKey('act-type')), matching: find.text('排序'));
    await tester.ensureVisible(type);
    await tester.tap(type);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('act-prompt')), '煮麵的步驟');
    for (final (i, text) in ['燒水', '下麵', '加鹽', '起鍋'].indexed) {
      await tester.ensureVisible(find.byKey(ValueKey('order-step-$i')));
      await tester.enterText(find.byKey(ValueKey('order-step-$i')), text);
    }
    await _tap(tester, 'order-swap-1');
    await _tap(tester, 'order-swap-2');
    // A step added and removed again (its text field let go with it) leaves the four.
    await _tap(tester, 'order-step-add');
    await tester.enterText(find.byKey(const ValueKey('order-step-4')), '多的');
    await _tap(tester, 'order-step-remove-4');
    expect(find.byKey(const ValueKey('order-step-4')), findsNothing);
    await _tap(tester, 'act-save');
    final item = (sent!['items'] as List).single as Map;
    expect(item['type'], 'ordering');
    expect(item['ordering'], ActivityItem.fromJson(_item(withKey: true)).toInput()['ordering']);
    expect(tester.takeException(), isNull);
  });
}
