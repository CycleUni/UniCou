import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';

void main() {
  testWidgets('student: the reason is optional and sent with the answer', (tester) async {
    final sent = <Map<String, dynamic>>[];
    final api = await signedInApi({
      ...activityRoutes(
        role: 'student',
        activity: activityJson(status: 'open', withKey: false),
      ),
      'GET /activities/q1/my-response': (o) async => json({'source': 'live', 'phase': 'open', 'run_no': 1, 'results': <Object>[]}),
      'POST /activities/q1/responses': (o) async {
        sent.add(bodyOf(o));
        return json({
          'response_id': 'r1',
          'rev': 1,
          'accepted_at': DateTime.now().millisecondsSinceEpoch,
          'ends_at': null,
          'revise_allowed': false,
        });
      },
    }, me: meJson(id: 's1', role: 'student'));
    await bootApp(tester, api, location: '/courses/c1/live', settle: false);
    await connectLive(
      tester,
      api,
      activities: [
        {...liveActivity(), 'reason': true},
      ],
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('option-1')));
    await tester.ensureVisible(find.byKey(const ValueKey('answer-reason')));
    await tester.enterText(find.byKey(const ValueKey('answer-reason')), '  因為二加起來  ');
    await tester.pump();
    await tester.ensureVisible(find.byKey(const ValueKey('submit-answer')));
    await tester.tap(find.byKey(const ValueKey('submit-answer')));
    await tester.pumpAndSettle();
    expect(sent.single['reason'], '因為二加起來');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('teacher: the grouped reasons show which option they came with, and no names', (tester) async {
    final api = await signedInApi({
      ...activityRoutes(),
      'GET /activities/q1': (o) async => json(activityJson(status: 'closed')),
      'GET /activities/q1/reasons': (o) async => json({
        'supported': true,
        'enabled': true,
        'count': 4,
        'minimum': 3,
        'results': [
          for (final r in ['因為兩個一加起來', '兩個一加起來就是', '兩個一加起來的結果'])
            {
              'reason': r,
              'option_ids': ['o1'],
            },
          {'reason': '亂猜', 'option_ids': null},
        ],
      }),
    });
    await bootApp(tester, api, location: '/courses/c1/activities/q1/clusters?source=reasons', size: const Size(900, 1600));
    expect(find.text('理由分群'), findsWidgets);
    expect(find.text('A × 3'), findsOneWidget);
    expect(find.text('4 則答案 · 1 群 · 未分類 1 則（25%）'), findsOneWidget);
  });

  testWidgets('teacher console: asking for a reason is a switch', (tester) async {
    final puts = <Map<String, dynamic>>[];
    var enabled = false;
    final api = await signedInApi({
      ...activityRoutes(),
      'GET /activities/q1': (o) async => json(activityJson(status: 'closed')),
      'GET /activities/q1/reasons': (o) async =>
          json({'supported': true, 'enabled': enabled, 'count': 2, 'minimum': 3, 'results': <Object>[]}),
      'PUT /activities/q1/reasons': (o) async {
        puts.add(bodyOf(o));
        enabled = true;
        return json({'enabled': true});
      },
    });
    await bootApp(tester, api, location: '/courses/c1/live/q1', size: const Size(1280, 1600), settle: false);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('目前僅 2 則理由。為避免識別作答者，至少須有 3 則才會顯示。'), findsOneWidget);
    expect(find.byKey(const ValueKey('open-reasons')), findsNothing);
    await tester.ensureVisible(find.byKey(const ValueKey('ask-reason')));
    await tester.tap(find.byKey(const ValueKey('ask-reason')));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(puts.single, {'enabled': true});
    await tester.pumpWidget(const SizedBox());
  });
}
