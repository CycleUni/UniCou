import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';

void main() {
  testWidgets('student: the card appears with the pulse, the third tap sends all three, then it goes with the pulse', (tester) async {
    final sent = <Object?>[];
    final endsAt = DateTime.now().millisecondsSinceEpoch + 30000;
    final api = await signedInApi({
      ...activityRoutes(
        role: 'student',
        activity: activityJson(status: 'open', withKey: false),
      ),
      'PUT /courses/c1/live-feedback/pulse/mine': (o) async {
        sent.add(bodyOf(o));
        return json({
          'round': 1,
          'running': {'ends_at': endsAt, 'answered': true},
        });
      },
    }, me: meJson(id: 's1', role: 'student'));
    await bootApp(tester, api, location: '/courses/c1/live', settle: false);
    await connectLive(tester, api);
    expect(find.byKey(const ValueKey('pulse-card')), findsNothing);

    api.live.last.push('pulse.state', seq: 2, data: {'round': 1, 'ends_at': endsAt});
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('pulse-card')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('pulse-understanding-lost')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('pulse-pace-fast')));
    await tester.pump();
    expect(sent, isEmpty);
    await tester.tap(find.byKey(const ValueKey('pulse-volume-ok')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(sent, [
      {'understanding': 'lost', 'pace': 'fast', 'volume': 'ok'},
    ]);
    expect(find.byKey(const ValueKey('pulse-sent')), findsOneWidget);

    api.live.last.push('pulse.state', seq: 3, data: {'round': 1, 'ends_at': null});
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('pulse-card')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('staff: one button starts it; the count while it runs, then the advice and the shares', (tester) async {
    final endsAt = DateTime.now().millisecondsSinceEpoch + 30000;
    var started = 0;
    final api = await signedInApi({
      ...activityRoutes(
        list: [activityRow()],
        activity: activityJson(status: 'open'),
      ),
      'POST /courses/c1/live-feedback/pulse': (o) async {
        started++;
        return json({
          'round': 1,
          'running': {'ends_at': endsAt, 'responders': 0},
          'results': <Object>[],
        });
      },
    });
    await bootApp(tester, api, location: '/courses/c1/live', settle: false);
    await connectLive(tester, api);
    expect(find.text('30 秒理解度調查'), findsOneWidget);
    expect(find.textContaining('脈衝'), findsNothing);
    await tester.ensureVisible(find.byKey(const ValueKey('pulse-start')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('pulse-start')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(started, 1);
    expect(find.byKey(const ValueKey('pulse-running')), findsOneWidget);

    api.live.last.push('pulse.update', seq: 2, data: {'round': 1, 'responders': 12});
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('12 人已回答'), findsOneWidget);

    api.live.last.push('pulse.state', seq: 3, data: {'round': 1, 'ends_at': null});
    api.live.last.push(
      'pulse.result',
      seq: 4,
      data: {
        'round': 1,
        'running': null,
        'results': [
          {
            'round': 1,
            'at': 0,
            'responders': 10,
            'counts': {
              'understanding': {'clear': 5, 'partly': 1, 'lost': 4},
              'pace': {'slow': 0, 'ok': 10, 'fast': 0},
              'volume': {'quiet': 0, 'ok': 10, 'loud': 0},
            },
            'alerts': ['reteach'],
          },
        ],
      },
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('上一次即時回饋 · 10 人回答'), findsOneWidget);
    expect(find.textContaining('脈衝'), findsNothing);
    expect(find.text('40% 學生表示不理解：建議以其他方式重新說明'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('pulse-hide')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('pulse-result')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('staff: too few answers shows no shares', (tester) async {
    final api = await signedInApi({
      ...activityRoutes(
        list: [activityRow()],
        activity: activityJson(status: 'open'),
      ),
    });
    await bootApp(tester, api, location: '/courses/c1/live', settle: false);
    await connectLive(tester, api);
    api.live.last.push(
      'pulse.result',
      seq: 2,
      data: {
        'round': 1,
        'running': null,
        'results': [
          {'round': 1, 'at': 0, 'responders': 3, 'counts': null, 'alerts': <Object>[]},
        ],
      },
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('pulse-too-few')), findsOneWidget);
    expect(find.textContaining('%'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('staff on a narrow phone: with feedback open the pulse can still be started, without overflowing', (tester) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = await signedInApi({
      ...activityRoutes(
        list: [activityRow()],
        activity: activityJson(status: 'open'),
      ),
    });
    await bootApp(tester, api, location: '/courses/c1/live', settle: false);
    await connectLive(tester, api);
    api.live.last.push('feedback.state', seq: 2, data: {'open': true, 'opened_at': 0, 'round': 1});
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('pulse-start')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
