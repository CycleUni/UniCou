// Sets and exams on the projector and in the console: one item at a time, with previous / next, the item
// numbers and ← → (SDD §22.25).
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';

const large = Size(1280, 900);

final _items = [setItemJson('a1', prompt: '第一題'), setItemJson('a2', prompt: '第二題'), setItemJson('a3', type: 'text', prompt: '第三題')];

Map<String, Object?> _itemStats(String id, String type, Map<String, int> counts, int answered) => {
  'item_id': id,
  'type': type,
  'answered_count': answered,
  'option_counts': counts,
  'correct_count': null,
};

Map<String, Object?> _setStats({int a2b = 1}) => {
  'answered_count': 4,
  'roster_count': 30,
  'items': [
    _itemStats('a1', 'single', {'a1a': 3, 'a1b': 1}, 4),
    _itemStats('a2', 'single', {'a2a': 1, 'a2b': a2b}, 1 + a2b),
    _itemStats('a3', 'text', {}, 2),
  ],
};

Future<FakeApi> _api({String kind = 'set'}) => signedInApi({
  ...activityRoutes(
    activity: {
      ...activityJson(status: 'open'),
      'kind': kind,
      'title': '小考',
      'items': _items,
    },
    stats: _setStats(),
  ),
  'GET /activities/q1/responses': (o) async => json({
    'source': 'live',
    'phase': 'open',
    'anonymous': false,
    'results': [
      if (o.queryParameters['item'] == null || o.queryParameters['item'] == 'a3')
        {...responseJson('r1', text: '光合作用', name: null), 'item_id': 'a3'},
      if (o.queryParameters['item'] == null || o.queryParameters['item'] == 'a1')
        {
          ...responseJson('r2', options: ['a1a'], name: null),
          'item_id': 'a1',
        },
    ],
    'next_cursor': null,
  }),
});

Map<String, dynamic> _live({String kind = 'set', bool revealed = false}) => liveActivity(kind: kind, items: _items, revealed: revealed);

void main() {
  testWidgets('projector: steps through a set with the buttons, the numbers and ← →; each item its own chart and answers', (tester) async {
    final api = await _api();
    await bootApp(tester, api, location: '/courses/c1/live', size: large, settle: false);
    await connectLive(tester, api, activities: [_live()]);
    await tester.tap(find.byKey(const ValueKey('live-projector')));
    await tester.pumpAndSettle();

    expect(find.text('第 1 / 3 題'), findsOneWidget);
    expect(find.text('第一題'), findsOneWidget);
    expect(find.text('3 票 · 75%'), findsOneWidget);
    expect(find.text('本題 4 份作答'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('item-nav-next')));
    await tester.pumpAndSettle();
    expect(find.text('第 2 / 3 題'), findsOneWidget);
    expect(find.text('第二題'), findsOneWidget);
    expect(find.text('第一題'), findsNothing);
    expect(find.text('1 票 · 50%'), findsNWidgets(2));

    // Live counts for this item.
    api.live.last.push('stats.update', seq: 2, data: {'activity_id': 'q1', 'run_no': 1, ..._setStats(a2b: 3)});
    await tester.pumpAndSettle();
    expect(find.text('3 票 · 75%'), findsOneWidget);
    expect(find.text('本題 4 份作答'), findsOneWidget);

    // → : the open item, its answers only (projector view), cards or a word cloud.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(find.text('第 3 / 3 題'), findsOneWidget);
    final wallCall = api.calls('GET', '/activities/q1/responses').last;
    expect(wallCall.queryParameters['item'], 'a3');
    expect(wallCall.queryParameters['view'], 'projector');
    expect(find.byKey(const ValueKey('wall-r1')), findsOneWidget);
    expect(find.byKey(const ValueKey('wall-r2')), findsNothing);
    expect(find.byKey(const ValueKey('wall-name-r1')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('wall-mode-cloud')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('word-cloud')), findsOneWidget);
    // The last item: → stays, "next" is off.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(find.text('第 3 / 3 題'), findsOneWidget);

    // A number jumps straight there; ← steps back.
    await tester.tap(find.byKey(const ValueKey('item-nav-0')));
    await tester.pumpAndSettle();
    expect(find.text('第一題'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(find.text('第 1 / 3 題'), findsOneWidget);

    // Revealed: the key of the item on screen.
    expect(find.byKey(const ValueKey('correct-0')), findsNothing);
    api.live.last.push(
      'activity.updated',
      seq: 3,
      data: {
        'activity_id': 'q1',
        'run_no': 1,
        'phase': 'open',
        'opened_at': 0,
        'ends_at': DateTime.now().millisecondsSinceEpoch + 60000,
        'allow_revise': false,
        'revealed': true,
        'show_names': false,
      },
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('correct-0')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('console: all items or one picked (row, ← →); the projector opens on the picked item (exam)', (tester) async {
    final api = await _api(kind: 'exam');
    await bootApp(tester, api, location: '/courses/c1/live', size: large, settle: false);
    await connectLive(tester, api, activities: [_live(kind: 'exam')]);

    // Every item by default.
    expect(find.byKey(const ValueKey('console-item-nav')), findsOneWidget);
    expect(find.text('第一題'), findsOneWidget);
    expect(find.text('第二題'), findsOneWidget);
    expect(find.byKey(const ValueKey('chart-2')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('item-nav-1')));
    await tester.pumpAndSettle();
    expect(find.text('第一題'), findsNothing);
    expect(find.text('第二題'), findsOneWidget);
    expect(find.byKey(const ValueKey('chart-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('chart-2')), findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(find.text('第三題'), findsOneWidget);
    expect(find.text('第二題'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(find.text('第二題'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('live-projector')));
    await tester.pumpAndSettle();
    expect(find.text('第 2 / 3 題'), findsOneWidget);
    expect(find.byKey(const ValueKey('projector-prompt')), findsOneWidget);
    expect(find.text('第二題'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('projector-close')));
    await tester.pumpAndSettle();

    // "All" again.
    await tester.tap(find.byKey(const ValueKey('item-nav-all')));
    await tester.pumpAndSettle();
    expect(find.text('第一題'), findsOneWidget);
    expect(find.text('第三題'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('projector: an open exam shows only how many answered — no key, chart or answers — until it ends', (tester) async {
    final api = await _api(kind: 'exam');
    await bootApp(tester, api, location: '/courses/c1/live', size: large, settle: false);
    await connectLive(tester, api, activities: [_live(kind: 'exam', revealed: true)]);
    await tester.tap(find.byKey(const ValueKey('live-projector')));
    await tester.pumpAndSettle();
    expect(find.text('第一題'), findsOneWidget);
    expect(find.byKey(const ValueKey('projector-answered')), findsOneWidget);
    expect(find.text('結束後顯示結果'), findsOneWidget);
    expect(find.byKey(const ValueKey('correct-0')), findsNothing);
    expect(find.byKey(const ValueKey('projector-bars-a1')), findsNothing);
    // An open question of the exam: no answer cards either.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(find.text('第三題'), findsOneWidget);
    expect(find.text('光合作用'), findsNothing);
    expect(find.byKey(const ValueKey('wall-mode-cards')), findsNothing);

    // Over (closing): the results show.
    api.live.last.push('activity.closed', seq: 3, data: {'activity_id': 'q1', 'closed_at': 0, 'reason': 'manual'});
    await tester.pumpAndSettle();
    expect(find.text('結束後顯示結果'), findsNothing);
    expect(find.text('光合作用'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
