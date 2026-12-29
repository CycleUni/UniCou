import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/config/app_config.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';

const _on = AppConfig(decisionCardEnabled: true);
const _large = Size(1280, 900);

Map<String, Object?> _state({bool held = false}) => {
  'activity_id': 'q1',
  'run_no': 1,
  'phase': 'open',
  'opened_at': 0,
  'ends_at': null,
  'allow_revise': false,
  'revealed': false,
  'show_names': false,
  if (held) 'held': true,
};

Map<String, Object?> _card({String recommendation = 'discuss', String? teacherAction, String? chosen, Map<String, Object?>? verify}) => {
  'round': 1,
  'thresholds_version': 'global_v1',
  'recommendation': recommendation,
  'confidence': 'high',
  'low_participation': false,
  'joined': 40,
  'answered': 36,
  'suppressed': false,
  'correct_rate': 0.5,
  'nonresponse_rate': 0.1,
  'distractor': {'option_id': 'o2', 'rate': 0.4, 'clustered': true},
  'sure_wrong': null,
  'teacher_action': teacherAction,
  'chosen_action': chosen,
  'override_reason': null,
  'actions': {'discuss': teacherAction == null, 'verify': verify},
};

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  testWidgets('teacher: one tap for the card, one for the action, then an optional reason', (tester) async {
    final sent = <Object?>[];
    Map<String, Object?>? card;
    final api = await signedInApi({
      ...activityRoutes(activity: activityJson(status: 'open')),
      'GET /activities/q1/decision': (o) async => json({'card': card, 'repair': null}),
      'POST /activities/q1/decision': (o) async {
        card = _card();
        return json({'card': card, 'repair': null});
      },
      'POST /activities/q1/decision/action': (o) async {
        sent.add(bodyOf(o));
        card = _card(teacherAction: 'changed', chosen: 'advance');
        return json({'action': 'advance', 'verify_activity_id': null});
      },
      'PUT /activities/q1/decision/reason': (o) async {
        sent.add(bodyOf(o));
        return json({'reason': 'no_time'});
      },
    });
    await bootApp(tester, api, location: '/courses/c1/live', size: _large, settle: false, config: _on);
    await connectLive(tester, api, activities: [liveActivity(withKey: true)]);
    await _settle(tester);

    await tester.ensureVisible(find.byKey(const ValueKey('decision-ask')));
    await tester.tap(find.byKey(const ValueKey('decision-ask')));
    await _settle(tester);
    api.live.last.push('activity.updated', seq: 2, data: _state(held: true));
    await _settle(tester);
    expect(find.byKey(const ValueKey('decision-rec-discuss')), findsOneWidget);
    expect(find.textContaining('答對率 50%'), findsOneWidget);
    expect(find.text('最多學生誤選 B（40%）'), findsOneWidget);
    expect(find.textContaining('閾值 global_v1'), findsOneWidget);
    // No verification question linked: the button says why it is off.
    expect(find.byKey(const ValueKey('decision-no-verify')), findsOneWidget);

    await tester.ensureVisible(find.byKey(const ValueKey('decision-advance')));
    await tester.tap(find.byKey(const ValueKey('decision-advance')));
    await _settle(tester);
    expect(sent.single, {'action': 'advance'});
    expect(find.byKey(const ValueKey('decision-card')), findsNothing);
    expect(find.byKey(const ValueKey('decision-done')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('decision-reason-no_time')));
    await tester.tap(find.byKey(const ValueKey('decision-reason-no_time')));
    await _settle(tester);
    expect(sent.last, {'reason': 'no_time'});
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('teacher: the card comes up by itself when the question ends', (tester) async {
    var taken = 0;
    final api = await signedInApi({
      ...activityRoutes(activity: activityJson(status: 'open')),
      'GET /activities/q1/decision': (o) async => json({'card': null, 'repair': null}),
      'POST /activities/q1/decision': (o) async {
        taken++;
        return json({'card': _card(recommendation: 'advance'), 'repair': null});
      },
    });
    await bootApp(tester, api, location: '/courses/c1/live', size: _large, settle: false, config: _on);
    await connectLive(tester, api, activities: [liveActivity(withKey: true)]);
    await _settle(tester);
    expect(taken, 0);
    api.live.last.push('activity.closed', seq: 2, data: {'activity_id': 'q1', 'run_no': 1, 'closed_at': 0, 'reason': 'timer'});
    await _settle(tester);
    expect(taken, 1);
    expect(find.byKey(const ValueKey('decision-rec-advance')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('teacher on a phone: a verification question shows whether it repaired the idea', (tester) async {
    final api = await signedInApi({
      ...activityRoutes(activity: activityJson(status: 'open')),
      'GET /activities/q1/decision': (o) async => json({
        'card': null,
        'repair': {'source_activity_id': 'q0', 'verdict': 'repaired', 'correct_rate': 0.8, 'cluster_rate': 0.05},
      }),
    });
    await bootApp(tester, api, location: '/courses/c1/live', size: const Size(360, 740), settle: false, config: _on);
    await connectLive(tester, api, activities: [liveActivity(withKey: true)]);
    await _settle(tester);
    expect(find.byKey(const ValueKey('repair-repaired'), skipOffstage: false), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('projector: only the count while answering, a neutral screen while the teacher decides', (tester) async {
    final api = await signedInApi({
      ...activityRoutes(
        activity: activityJson(status: 'open'),
        stats: statsJson(o1: 3, o2: 1),
      ),
      'GET /activities/q1/decision': (o) async => json({'card': null, 'repair': null}),
    });
    await bootApp(tester, api, location: '/courses/c1/live', size: _large, settle: false, config: _on);
    await connectLive(tester, api, activities: [liveActivity(withKey: true)]);
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('live-projector')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('projector-answering')), findsOneWidget);
    expect(find.text('3 票 · 75%'), findsNothing);

    api.live.last.push('activity.updated', seq: 2, data: _state(held: true));
    await _settle(tester);
    expect(find.byKey(const ValueKey('projector-confirming')), findsOneWidget);
    expect(find.text('教師確認中'), findsOneWidget);
    expect(find.text('3 票 · 75%'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('student: once the teacher stops the question there is nothing left to send', (tester) async {
    final api = await signedInApi({
      ...activityRoutes(
        role: 'student',
        activity: activityJson(status: 'open', withKey: false),
      ),
      'GET /activities/q1/my-response': (o) async => json({'source': 'live', 'phase': 'open', 'run_no': 1, 'results': <Object>[]}),
    }, me: meJson(id: 's1', role: 'student'));
    await bootApp(tester, api, location: '/courses/c1/live', settle: false, config: _on);
    await connectLive(tester, api, activities: [liveActivity()]);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('submit-answer')), findsOneWidget);

    api.live.last.push('activity.updated', seq: 2, data: _state(held: true));
    await _settle(tester);
    expect(find.byKey(const ValueKey('answer-held')), findsOneWidget);
    expect(find.byKey(const ValueKey('submit-answer')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('switched off: no button on the console; the projector still keeps the votes to itself while they answer', (tester) async {
    final api = await signedInApi({
      ...activityRoutes(
        activity: activityJson(status: 'open'),
        stats: statsJson(o1: 3, o2: 1),
      ),
    });
    await bootApp(tester, api, location: '/courses/c1/live', size: _large, settle: false);
    await connectLive(tester, api, activities: [liveActivity(withKey: true)]);
    await _settle(tester);
    expect(find.byKey(const ValueKey('decision-ask')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('live-projector')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('projector-answering')), findsOneWidget);
    expect(find.text('3 票 · 75%'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
