import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/fake_api.dart';
import 'peer_fixtures.dart';

const large = Size(1280, 900);

Future<void> tapKey(WidgetTester tester, String key) async {
  await tester.ensureVisible(find.byKey(ValueKey(key)));
  await tester.tap(find.byKey(ValueKey(key)));
  await tester.pumpAndSettle();
}

Map<String, Object?> targetsResponse(List<String> ids) => {
  'activity_id': 'p1',
  'run_no': 1,
  'mode': 'inter',
  'group_ids': ids,
  'targets': [for (final id in ids) peerTarget(id, id == 'g1' ? '第一組' : (id == 'g2' ? '第二組' : '第三組'))],
};

void main() {
  testWidgets('console: ranking with totals, reviewer count; pick the presenting group → PUT targets (T-PEER-03/04)', (tester) async {
    final puts = <Map<String, dynamic>>[];
    final api = await signedInApi({
      ...peerStaffRoutes(),
      'PUT /activities/p1/peer/targets': (o) async {
        puts.add(bodyOf(o));
        return json(targetsResponse((bodyOf(o)['group_ids'] as List<dynamic>).cast<String>()));
      },
    });
    await bootApp(tester, api, location: '/courses/c1/live/p1', size: large, settle: false);
    await connectLive(tester, api, activities: [livePeerJson(reviewerCount: 4)]);

    expect(find.byKey(const ValueKey('peer-mode-chip')), findsOneWidget);
    expect(find.text('組間互評'), findsOneWidget);
    expect(find.text('已有 4 人評分'), findsOneWidget);
    expect(find.byKey(const ValueKey('peer-targets-hint')), findsOneWidget);
    expect(find.text('尚未開放任何組別'), findsOneWidget);
    // Ranking: group 2 (#1, 12.5 / 15), group 1 (#2), group 3 unrated.
    expect(tester.widget<Text>(find.byKey(const ValueKey('peer-total-g:g2'))).data, '12.5 / 15');
    expect(find.text('10 / 15'), findsOneWidget);
    expect(find.text('未獲評分'), findsOneWidget);
    final order = [
      for (final k in ['g:g2', 'g:g1', 'g:g3']) tester.getTopLeft(find.byKey(ValueKey('peer-result-$k'))).dy,
    ];
    expect(order, orderedEquals([...order]..sort()));

    // The chips keep the groups' own order, whoever leads.
    final chips = [
      for (final g in ['g1', 'g2', 'g3']) tester.getTopLeft(find.byKey(ValueKey('peer-target-$g'))).dx,
    ];
    expect(chips, orderedEquals([...chips]..sort()));

    // Single presenter: picking group 1 then group 2 replaces it.
    await tapKey(tester, 'peer-target-g1');
    expect(puts.last, {
      'group_ids': ['g1'],
    });
    api.live.last.push('peer.targets', seq: 2, data: targetsResponse(['g1']));
    await tester.pumpAndSettle();
    expect(tester.widget<UChip>(find.byKey(const ValueKey('peer-target-g1'))).selected, isTrue);
    await tapKey(tester, 'peer-target-g2');
    expect(puts.last, {
      'group_ids': ['g2'],
    });
    // Several at once.
    await tapKey(tester, 'peer-multi');
    api.live.last.push('peer.targets', seq: 3, data: targetsResponse(['g2']));
    await tester.pumpAndSettle();
    await tapKey(tester, 'peer-target-g3');
    expect(puts.last, {
      'group_ids': ['g2', 'g3'],
    });
    await tapKey(tester, 'peer-close-all');
    expect(puts.last, {'group_ids': <Object>[]});
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the other class tools are in reach during a peer review', (tester) async {
    final api = await signedInApi(peerStaffRoutes());
    await bootApp(tester, api, location: '/courses/c1/live/p1', size: large, settle: false);
    await connectLive(tester, api, activities: [livePeerJson()]);
    await tapKey(tester, 'live-other-tools');
    expect(find.byKey(const ValueKey('class-tools-sheet')), findsOneWidget);
    // This console has no draw of its own.
    expect(find.byKey(const ValueKey('draw-open')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('results details: criterion averages, comments with the reviewer; hide reviewers re-reads', (tester) async {
    final api = await signedInApi({
      ...peerStaffRoutes(),
      'GET /activities/p1/peer/results': (o) async => json(peerResultsJson(withNames: o.queryParameters['hide_reviewers'] != 'true')),
    });
    await bootApp(tester, api, location: '/courses/c1/live/p1', size: large, settle: false);
    await connectLive(tester, api, activities: [livePeerJson()]);
    await tester.tap(find.byKey(const ValueKey('peer-result-g:g2')));
    await tester.pumpAndSettle();
    expect(find.text('內容：平均 4.5 / 5（4 人）'), findsOneWidget);
    expect(find.text('表達：平均 8 / 10（4 人）'), findsOneWidget);
    expect(find.text('投影片很清楚'), findsOneWidget);
    expect(find.textContaining('學生甲'), findsOneWidget);

    await tapKey(tester, 'peer-hide-reviewers');
    expect(api.calls('GET', '/activities/p1/peer/results').last.queryParameters['hide_reviewers'], 'true');
    expect(find.textContaining('學生甲'), findsNothing);
    expect(find.textContaining('匿名'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('reviews are polled while open; peer.targets re-reads; stop → settled results', (tester) async {
    var phase = 'open';
    var reviewers = 1;
    final api = await signedInApi({
      ...peerStaffRoutes(),
      'GET /activities/p1': (o) async => json(peerActivityJson(status: phase)),
      'GET /activities/p1/peer/results': (o) async => json(peerResultsJson(phase: phase, reviewers: reviewers)),
      'POST /activities/p1/close': (o) async => json({'activity_id': 'p1', 'phase': 'closing'}),
    });
    await bootApp(tester, api, location: '/courses/c1/live/p1', size: const Size(400, 900), settle: false);
    await connectLive(tester, api, activities: [livePeerJson()]);
    expect(find.text('已有 1 人評分'), findsOneWidget);
    reviewers = 3;
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(find.text('已有 3 人評分'), findsOneWidget);

    final before = api.calls('GET', '/activities/p1/peer/results').length;
    api.live.last.push('peer.targets', seq: 2, data: targetsResponse(['g3']));
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/activities/p1/peer/results').length, before + 1);

    await tapKey(tester, 'live-stop');
    await tapKey(tester, 'confirm-ok');
    expect(api.calls('POST', '/activities/p1/close'), hasLength(1));
    phase = 'closed';
    api.live.last.push('activity.closed', seq: 3, data: {'activity_id': 'p1', 'run_no': 1});
    api.live.last.push('activity.settled', seq: 4, data: {'activity_id': 'p1', 'run_no': 1, 'response_count': 9, 'kind': 'peer'});
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('peer-targets')), findsNothing);
    expect(find.byKey(const ValueKey('peer-result-g:g2')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('projector: presenting group and reviewer count while open; the ranking is held back until it ended', (tester) async {
    final api = await signedInApi(peerStaffRoutes(results: peerResultsJson(current: [peerTarget('g2', '第二組')])));
    await bootApp(tester, api, location: '/courses/c1/live/p1', size: large, settle: false);
    await connectLive(
      tester,
      api,
      activities: [
        livePeerJson(targets: [peerTarget('g2', '第二組')]),
      ],
    );
    await tapKey(tester, 'live-projector');
    expect(find.byKey(const ValueKey('projector-close')), findsOneWidget);
    expect(api.live.last.sent.where((m) => m['type'] == 'view').last['data'], {'mode': 'projector'});
    expect(find.text('報告中：第二組'), findsOneWidget);
    expect(find.byKey(const ValueKey('projector-reviewers')), findsOneWidget);
    expect(find.byKey(const ValueKey('projector-peer-later')), findsOneWidget);
    expect(find.byKey(const ValueKey('peer-result-g:g2')), findsNothing);
    expect(find.textContaining('12.5'), findsNothing);
    expect(api.calls('GET', '/activities/p1/peer/results').last.queryParameters['hide_reviewers'], 'true');
    expect(find.text('投影片很清楚'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('projector: after it ended the group ranking shows, still without comments', (tester) async {
    final api = await signedInApi(peerStaffRoutes(results: peerResultsJson(phase: 'closed')));
    await bootApp(tester, api, location: '/courses/c1/live/p1', size: large, settle: false);
    await connectLive(tester, api, activities: [livePeerJson(phase: 'closed')]);
    await tapKey(tester, 'live-projector');
    expect(find.byKey(const ValueKey('projector-peer-later')), findsNothing);
    expect(find.byKey(const ValueKey('peer-result-g:g2')), findsOneWidget);
    expect(find.text('投影片很清楚'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('projector: an intra-group ranking never shows member names', (tester) async {
    final results = {
      ...peerResultsJson(phase: 'closed'),
      'mode': 'intra',
      'targets': [
        {...peerTargetResult('g1', '第一組', rank: 1, total: 12, reviewers: 3), 'target_type': 'user', 'user_id': 'u1', 'display_name': '王小明'},
        {...peerTargetResult('g1', '第一組', rank: 2, total: 9, reviewers: 3), 'target_type': 'user', 'user_id': 'u2', 'display_name': '李小華'},
      ],
    };
    final api = await signedInApi(peerStaffRoutes(results: results));
    await bootApp(tester, api, location: '/courses/c1/live/p1', size: large, settle: false);
    await connectLive(
      tester,
      api,
      activities: [livePeerJson(phase: 'closed', mode: 'intra')],
    );
    await tapKey(tester, 'live-projector');
    expect(find.textContaining('王小明'), findsNothing);
    expect(find.textContaining('李小華'), findsNothing);
    expect(find.textContaining('成員 1'), findsOneWidget);
    expect(find.textContaining('成員 2'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
