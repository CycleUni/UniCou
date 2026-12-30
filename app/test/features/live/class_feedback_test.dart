import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/realtime/live_state.dart';
import 'package:unicou_app/features/live/class_feedback.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../../helpers/pump.dart';

Map<String, Object?> staffFeedback({bool open = true, int round = 1, Map<String, int> counts = const {}}) => {
  'open': open,
  'opened_at': open ? 0 : null,
  'round': round,
  'counts': {'ok': 0, 'lost': 0, 'fast': 0, 'slow': 0, ...counts},
  'responders': counts.values.fold<int>(0, (a, b) => a + b),
  'trend': <Object>[],
};

void main() {
  testWidgets('student: the bar shows only while feedback is on; a tap sends the choice, a second tap withdraws it', (tester) async {
    final sent = <Object?>[];
    final api = await signedInApi({
      ...activityRoutes(
        role: 'student',
        activity: activityJson(status: 'open', withKey: false),
      ),
      'PUT /courses/c1/live-feedback/mine': (o) async {
        final choice = bodyOf(o)['choice'];
        sent.add(choice);
        return json({
          'open': true,
          'opened_at': 0,
          'round': 1,
          'mine': choice == null ? null : {'choice': choice, 'expires_at': DateTime.now().millisecondsSinceEpoch + 600000},
        });
      },
    }, me: meJson(id: 's1', role: 'student'));
    await bootApp(tester, api, location: '/courses/c1/live', settle: false);
    await connectLive(tester, api);
    expect(find.byKey(const ValueKey('feedback-bar')), findsNothing);

    api.live.last.push('feedback.state', seq: 2, data: {'open': true, 'opened_at': 0, 'round': 1});
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('feedback-bar')), findsOneWidget);
    expect(find.text('不理解'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('feedback-lost')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('feedback-lost')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('feedback-fast')));
    await tester.pumpAndSettle();
    expect(sent, ['lost', null, 'fast']);

    api.live.last.push('feedback.state', seq: 3, data: {'open': false, 'round': 1});
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('feedback-bar')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('staff: switch on, live shares from feedback.update, reset and turn off from the menu', (tester) async {
    final calls = <String>[];
    final api = await signedInApi({
      ...activityRoutes(
        list: [activityRow()],
        activity: activityJson(status: 'open'),
      ),
      'PUT /courses/c1/live-feedback': (o) async {
        final open = bodyOf(o)['open'] == true;
        calls.add(open ? 'on' : 'off');
        return json(staffFeedback(open: open));
      },
      'POST /courses/c1/live-feedback/reset': (o) async {
        calls.add('reset');
        return json(staffFeedback(round: 2));
      },
    });
    await bootApp(tester, api, location: '/courses/c1/live', settle: false);
    await connectLive(tester, api);
    // Off: its row among the tools starts it, and the strip takes over.
    expect(find.byKey(const ValueKey('feedback-strip')), findsNothing);
    await showTool(tester, 'tool-feedback');
    await tester.tap(find.byKey(const ValueKey('tool-feedback')));
    await tester.pumpAndSettle();
    // The page takes no presses for half a second after a tool was switched on.
    await tester.pump(const Duration(milliseconds: 500));
    expect(calls, ['on']);
    expect(find.byKey(const ValueKey('feedback-strip')), findsOneWidget);
    expect(find.byKey(const ValueKey('tool-feedback')), findsNothing);
    expect(find.byKey(const ValueKey('feedback-row-lost')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('feedback-expand')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('feedback-row-lost')), findsOneWidget);
    // Nothing to compare yet: no empty strip between the shares and their buttons.
    expect(find.byKey(const ValueKey('feedback-trend')), findsNothing);

    api.live.last.push(
      'feedback.update',
      seq: 2,
      data: {
        'round': 1,
        'counts': {'ok': 1, 'lost': 3, 'fast': 0, 'slow': 0},
        'responders': 4,
        'point': {
          'at': 0,
          'counts': {'ok': 1, 'lost': 3},
        },
      },
    );
    await tester.pumpAndSettle();
    expect(find.text('不理解 3 人'), findsOneWidget);
    // The line starts with who is lost; a press on another row changes it.
    expect(find.text('不理解的比例變化'), findsOneWidget);
    expect(find.byKey(const ValueKey('feedback-trend-change')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('feedback-row-fast')));
    await tester.pumpAndSettle();
    expect(find.text('太快的比例變化'), findsOneWidget);
    expect(find.text('不理解的比例變化'), findsNothing);
    expect(find.text('4 人已回饋'), findsOneWidget);
    expect(find.text('3 人 · 75%'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const ValueKey('feedback-off')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('feedback-reset')));
    await tester.pumpAndSettle();
    // Starting over drops every vote: it asks first.
    expect(find.text('重新統計將清除目前所有學生的回饋，且無法復原。確定要重新統計嗎？'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    // On its line and above the shares.
    expect(find.text('0 人已回饋'), findsNWidgets(2));

    await tester.tap(find.text('關閉回饋'));
    await tester.pumpAndSettle();
    expect(calls, ['on', 'reset', 'off']);
    expect(find.byKey(const ValueKey('feedback-strip')), findsNothing);
    await showTool(tester, 'tool-feedback');
    await tester.pumpWidget(const SizedBox());
  });

  test('the chart by minute needs answers in two minutes', () {
    const min = 60000;
    LiveFeedback f(List<(int, int)> points) => LiveFeedback.fromJson({
      'open': true,
      'opened_at': 0,
      'trend': [
        for (final (at, ok) in points)
          {
            'at': at * min,
            'counts': {'ok': ok},
          },
      ],
    });
    expect(FeedbackTrend.compares(f([]), 5 * min), isFalse);
    expect(FeedbackTrend.compares(f([(5, 3)]), 5 * min), isFalse);
    // The answers of a minute stay in force until the next change.
    expect(FeedbackTrend.compares(f([(4, 3)]), 5 * min), isTrue);
    expect(FeedbackTrend.compares(f([(1, 0), (3, 0)]), 5 * min), isFalse);
    // From the first answer on; a minute without answers is a gap, not 0%.
    expect(FeedbackTrend.shares(f([(2, 3), (3, 0), (4, 1)]), 5 * min, 'ok'), [1, null, 1, 1]);
    expect(FeedbackTrend.shares(f([(4, 3)]), 5 * min, 'lost'), [0, 0]);
  });

  testWidgets('projector: big shares, no names', (tester) async {
    final api = await signedInApi({
      ...activityRoutes(
        list: [activityRow()],
        activity: activityJson(status: 'open'),
      ),
    });
    await bootApp(tester, api, location: '/courses/c1/live/feedback', size: const Size(1280, 800), settle: false);
    await connectLive(tester, api);
    api.live.last.push('feedback.state', seq: 2, data: {'open': true, 'opened_at': 0, 'round': 1});
    api.live.last.push(
      'feedback.update',
      seq: 3,
      data: {
        'round': 1,
        'counts': {'ok': 1, 'lost': 1, 'fast': 0, 'slow': 0},
        'responders': 2,
        'point': {
          'at': 0,
          'counts': {'ok': 1, 'lost': 1},
        },
      },
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('projector-feedback-responders')), findsOneWidget);
    // An empty bar looks empty, and a count and its share stay on one line.
    final row = find.byKey(const ValueKey('feedback-row-fast'));
    final bar = tester.widget<LinearProgressTrack>(find.descendant(of: row, matching: find.byType(LinearProgressTrack)));
    expect(bar.track.computeLuminance(), lessThan(0.1));
    final share = find.descendant(of: row, matching: find.textContaining('%'));
    final label = find.descendant(of: row, matching: find.text('太快'));
    expect(tester.getSize(share).height, tester.getSize(label).height);
    expect(find.text('2 人已回饋'), findsOneWidget);
    expect(find.text('1 人 · 50%'), findsNWidgets(2));
    expect(api.live.last.sent.where((m) => m['type'] == 'view').last['data'], {'mode': 'projector'});
    await tester.pumpWidget(const SizedBox());
  });
}
