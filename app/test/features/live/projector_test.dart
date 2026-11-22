import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/layout/theme.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';

const large = Size(1280, 900);

Map<String, Object?> updated({bool revealed = false, bool showNames = false}) => {
  'activity_id': 'q1',
  'run_no': 1,
  'phase': 'open',
  'opened_at': 0,
  'ends_at': DateTime.now().millisecondsSinceEpoch + 60000,
  'allow_revise': false,
  'revealed': revealed,
  'show_names': showNames,
};

Future<void> openProjector(WidgetTester tester, FakeApi api, Map<String, dynamic> live) async {
  await bootApp(tester, api, location: '/courses/c1/live', size: large, settle: false);
  await connectLive(tester, api, activities: [live]);
  await tester.tap(find.byKey(const ValueKey('live-projector')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('choice: full screen, high contrast, live chart; the key only after reveal', (tester) async {
    final api = await signedInApi(
      activityRoutes(
        activity: activityJson(status: 'open'),
        stats: statsJson(o1: 3, o2: 1),
      ),
    );
    await openProjector(tester, api, liveActivity(withKey: true));
    expect(find.byType(ProjectorMode), findsOneWidget);
    expect(find.byKey(const ValueKey('back-to-courses')), findsNothing); // above the course shell
    expect(api.live.last.sent.where((m) => m['type'] == 'view').last['data'], {'mode': 'projector'});
    expect(find.byKey(const ValueKey('projector-prompt')), findsOneWidget);
    expect(find.text('已作答 4 / 30'), findsOneWidget);
    expect(find.text('3 票 · 75%'), findsOneWidget);
    expect(find.byKey(const ValueKey('correct-0')), findsNothing);

    api.live.last.push('stats.update', seq: 2, data: {'activity_id': 'q1', 'run_no': 1, ...statsJson(o1: 3, o2: 2)});
    await tester.pumpAndSettle();
    expect(find.text('已作答 5 / 30'), findsOneWidget);

    api.live.last.push('activity.updated', seq: 3, data: updated(revealed: true));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('correct-0')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('projector-close')));
    await tester.pumpAndSettle();
    expect(api.live.last.sent.where((m) => m['type'] == 'view').last['data'], {'mode': 'console'});
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('answer wall: projector view without names until "show names" is on (D-21)', (tester) async {
    var withNames = false;
    final api = await signedInApi({
      ...activityRoutes(
        activity: activityJson(status: 'open', type: 'text'),
        stats: statsJson(type: 'text'),
      ),
      'GET /activities/q1/responses': (o) async => json({
        'source': 'live',
        'phase': 'open',
        'anonymous': false,
        'results': [responseJson('r1', text: '很有收穫', name: withNames ? '學生甲' : null)],
        'next_cursor': null,
      }),
    });
    await openProjector(tester, api, liveActivity(type: 'text'));
    expect(api.calls('GET', '/activities/q1/responses').last.queryParameters['view'], 'projector');
    expect(find.byKey(const ValueKey('wall-r1')), findsOneWidget);
    expect(find.text('很有收穫'), findsOneWidget);
    expect(find.byKey(const ValueKey('wall-name-r1')), findsNothing);

    withNames = true;
    api.live.last.push('activity.updated', seq: 2, data: updated(showNames: true));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('wall-name-r1')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('stopped: shows the phase instead of the countdown', (tester) async {
    final api = await signedInApi(
      activityRoutes(
        activity: activityJson(status: 'open'),
        stats: statsJson(o1: 1),
      ),
    );
    await openProjector(tester, api, liveActivity(withKey: true));
    expect(find.byKey(const ValueKey('countdown')), findsWidgets);
    api.live.last.push('activity.closed', seq: 2, data: {'activity_id': 'q1', 'closed_at': 0, 'reason': 'manual'});
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('projector-phase')), findsOneWidget);
    expect(find.text('結算中…'), findsWidgets);
    await tester.pumpWidget(const SizedBox());
  });
}
