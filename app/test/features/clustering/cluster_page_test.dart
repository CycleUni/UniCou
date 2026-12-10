import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';

const _texts = ['植物行光合作用製造養分', '植物透過光合作用製造養分', '地球引力把蘋果往下拉', '蘋果受到地球引力往下掉', '我不知道耶'];

Map<String, dynamic> _page(List<String> texts) => {
  'source': 'd1',
  'phase': 'closed',
  'anonymous': false,
  'results': [
    for (var i = 0; i < texts.length; i++)
      {
        'response_id': 'r$i',
        'item_id': 'i1',
        'answer': {'text': texts[i]},
        'submitted_at': i,
        'rev': 1,
        'user_id': 's$i',
        'display_name': '學生$i',
      },
  ],
  'next_cursor': null,
};

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.tap(f);
  await tester.pumpAndSettle();
}

Finder _prefixed(String prefix) => find.byWidgetPredicate((w) {
  final k = w.key;
  return k is ValueKey<String> && k.value.startsWith(prefix);
});

void main() {
  testWidgets('groups and the unclustered pool without any name; merge, assign and pin to the wall', (tester) async {
    var fetches = 0;
    final api = await signedInApi({
      ...activityRoutes(),
      'GET /activities/q1': (o) async => json(activityJson(type: 'text', status: 'closed')),
      'GET /activities/q1/responses': (o) async {
        fetches++;
        return json(_page(_texts));
      },
    });
    await bootApp(tester, api, location: '/courses/c1/activities/q1/clusters', size: const Size(900, 2000));
    expect(find.text('5 則答案 · 2 群 · 未分類 1 則（20%）'), findsOneWidget);
    expect(_prefixed('cluster-group-'), findsNWidgets(2));
    expect(find.textContaining('學生'), findsNothing);
    expect(fetches, 1);

    // Nothing pinned yet.
    UButton button(String key) => tester.widget<UButton>(find.byKey(ValueKey(key)));
    expect(button('cluster-wall').onPressed, isNull);

    await _tap(tester, find.byKey(const ValueKey('cluster-assign')));
    await tester.pump(const Duration(seconds: 5));
    await _tap(tester, _prefixed('cluster-merge-').first);
    await _tap(tester, find.textContaining('併入「').last);
    expect(_prefixed('cluster-group-'), findsOneWidget);

    await _tap(tester, _prefixed('cluster-pin-'));
    await _tap(tester, find.byKey(const ValueKey('cluster-wall')));
    expect(find.byKey(const ValueKey('cluster-wall-0')), findsOneWidget);
    expect(find.textContaining('學生'), findsNothing);
  });

  testWidgets('the follow-up poll is made from edited representative answers and only after answering stops', (tester) async {
    Map<String, dynamic>? created;
    final api = await signedInApi({
      ...activityRoutes(),
      'GET /activities/q1': (o) async => json(activityJson(type: 'text', status: 'closed', anonymous: true)),
      'GET /activities/q1/responses': (o) async => json(_page(_texts)),
      'POST /courses/c1/activities': (o) async {
        created = bodyOf(o);
        return json(activityJson(id: 'q2'), 201);
      },
    });
    await bootApp(tester, api, location: '/courses/c1/activities/q1/clusters', size: const Size(900, 2000));
    await _tap(tester, find.byKey(const ValueKey('cluster-poll')));
    await tester.enterText(find.byKey(const ValueKey('cluster-poll-option-0')), '改寫過的選項');
    await tester.pump();
    await _tap(tester, find.byKey(const ValueKey('cluster-poll-create')));
    final item = (created!['items'] as List<dynamic>).single as Map<String, dynamic>;
    expect(created!['kind'], 'question');
    expect(created!['anonymous'], true);
    expect(item['type'], 'single');
    expect([for (final o in item['options'] as List<dynamic>) (o as Map)['label']], contains('改寫過的選項'));
    expect(item['options'], hasLength(2));
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('while the question is open the poll is not offered', (tester) async {
    final api = await signedInApi({
      ...activityRoutes(),
      'GET /activities/q1': (o) async => json(activityJson(type: 'text', status: 'open')),
      'GET /activities/q1/responses': (o) async => json(_page(_texts)),
    });
    await bootApp(tester, api, location: '/courses/c1/activities/q1/clusters', size: const Size(900, 2000));
    expect(tester.widget<UButton>(find.byKey(const ValueKey('cluster-poll'))).onPressed, isNull);
  });

  testWidgets('dragging a group onto another merges them', (tester) async {
    final api = await signedInApi({
      ...activityRoutes(),
      'GET /activities/q1': (o) async => json(activityJson(type: 'text', status: 'closed')),
      'GET /activities/q1/responses': (o) async => json(_page(_texts)),
    });
    await bootApp(tester, api, location: '/courses/c1/activities/q1/clusters', size: const Size(900, 2000));
    final reps = _prefixed('cluster-rep-');
    final drag = await tester.startGesture(tester.getCenter(reps.first));
    await tester.pump(const Duration(milliseconds: 600));
    await drag.moveTo(tester.getCenter(reps.last));
    await tester.pump();
    await drag.up();
    await tester.pumpAndSettle();
    expect(_prefixed('cluster-group-'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
