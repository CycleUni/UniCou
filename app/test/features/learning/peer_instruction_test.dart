import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';

const large = Size(1280, 900);

/// `activity.updated` as the DO sends it once confidence is on / the discussion started.
Map<String, Object?> state({bool confidence = true, bool revealed = false, int? discussionEndsAt}) => {
  'activity_id': 'q1',
  'run_no': 1,
  'phase': 'open',
  'opened_at': 0,
  'ends_at': null,
  'allow_revise': false,
  'revealed': revealed,
  'show_names': false,
  if (confidence) 'confidence': true,
  if (discussionEndsAt != null) 'two_round': {'discussion_ends_at': discussionEndsAt},
};

int inMs(int ms) => DateTime.now().millisecondsSinceEpoch + ms;

Map<String, Object?> report({
  bool twoRounds = false,
  bool confidence = false,
  Map<String, Object?>? transfer,
  Map<String, Object?>? result,
  bool suppressed = false,
}) => {
  'activity_id': 'q1',
  'supported': true,
  'settings': {'confidence': confidence, 'transfer': transfer},
  'two_rounds': twoRounds,
  'discussion_ends_at': null,
  'answered': 10,
  'suppressed': suppressed,
  'result': result,
  'transfer_result': null,
};

const twoRoundResult = {
  'item_id': 'i1',
  'confidence': {
    'answered': 10,
    'levels': <Object>[],
    'quadrants': {'sure_correct': 4, 'sure_wrong': 3, 'unsure_correct': 2, 'unsure_wrong': 1},
  },
  'rounds': {
    'first': {
      'answered': 10,
      'option_counts': {'o1': 4, 'o2': 6},
      'correct_count': 4,
    },
    'second': {
      'answered': 10,
      'option_counts': {'o1': 9, 'o2': 1},
      'correct_count': 9,
    },
    'revoted': 8,
    'changed': 5,
    'transitions': {'right_right': 4, 'right_wrong': 0, 'wrong_right': 5, 'wrong_wrong': 1},
  },
  'verdict': 'understood_after_discussion',
};

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

UButton submitButton(WidgetTester tester) =>
    tester.widget<UButton>(find.descendant(of: find.byKey(const ValueKey('submit-answer')), matching: find.byType(UButton)));

void main() {
  testWidgets('student: confidence is required, nobody answers during the discussion, then one more vote', (tester) async {
    final sent = <Map<String, dynamic>>[];
    final api = await signedInApi({
      ...activityRoutes(
        role: 'student',
        activity: activityJson(status: 'open', withKey: false),
      ),
      'GET /activities/q1/my-response': (o) async => json({'source': 'live', 'phase': 'open', 'run_no': 1, 'results': <Object>[]}),
      'POST /activities/q1/responses': (o) async {
        sent.add(bodyOf(o));
        return json({'response_id': 'r1', 'rev': sent.length, 'accepted_at': inMs(0), 'ends_at': null, 'revise_allowed': false});
      },
    }, me: meJson(id: 's1', role: 'student'));
    await bootApp(tester, api, location: '/courses/c1/live', settle: false);
    await connectLive(
      tester,
      api,
      activities: [
        {...liveActivity(), 'confidence': true},
      ],
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('option-1')));
    await tester.pump();
    expect(submitButton(tester).onPressed, isNull, reason: 'no confidence chosen yet');
    await tester.ensureVisible(find.byKey(const ValueKey('confidence-sure')));
    await tester.tap(find.byKey(const ValueKey('confidence-sure')));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const ValueKey('submit-answer')));
    await tester.tap(find.byKey(const ValueKey('submit-answer')));
    await tester.pumpAndSettle();
    expect(sent.single['confidence'], 'sure');

    api.live.last.push('activity.updated', seq: 2, data: state(discussionEndsAt: inMs(60000)));
    await settle(tester);
    expect(find.byKey(const ValueKey('discussion-notice')), findsOneWidget);
    expect(find.byKey(const ValueKey('submit-answer')), findsNothing);

    api.live.last.push('activity.updated', seq: 3, data: state(discussionEndsAt: inMs(-1000)));
    await settle(tester);
    expect(find.byKey(const ValueKey('revote-hint')), findsOneWidget);
    expect(submitButton(tester).onPressed, isNull, reason: 'asks how sure again');
    await tester.ensureVisible(find.byKey(const ValueKey('option-0')));
    await tester.tap(find.byKey(const ValueKey('option-0')));
    await tester.ensureVisible(find.byKey(const ValueKey('confidence-guess')));
    await tester.tap(find.byKey(const ValueKey('confidence-guess')));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const ValueKey('submit-answer')));
    await tester.tap(find.byKey(const ValueKey('submit-answer')));
    await settle(tester);
    expect(sent.last['confidence'], 'guess');
    expect(sent, hasLength(2));
    expect(find.byKey(const ValueKey('revote-hint')), findsNothing);
    expect(find.byKey(const ValueKey('submit-answer')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('teacher: switch confidence on, start the discussion, read the verdict and how votes moved', (tester) async {
    final sent = <Map<String, dynamic>>[];
    var data = report();
    final api = await signedInApi({
      ...activityRoutes(activity: activityJson(status: 'open')),
      'GET /activities/q1/learning': (o) async => json(data),
      'PUT /activities/q1/learning': (o) async {
        sent.add(bodyOf(o));
        return json(<String, Object?>{});
      },
      'POST /activities/q1/rounds': (o) async {
        sent.add(bodyOf(o));
        data = report(twoRounds: true, confidence: true, result: twoRoundResult);
        return json(<String, Object?>{});
      },
    });
    await bootApp(tester, api, location: '/courses/c1/live', size: large, settle: false);
    await connectLive(tester, api, activities: [liveActivity(withKey: true)]);
    await settle(tester);
    expect(find.byKey(const ValueKey('peer-instruction')), findsOneWidget);

    await tester.ensureVisible(find.byKey(const ValueKey('collect-confidence')));
    await tester.tap(find.byKey(const ValueKey('collect-confidence')));
    await settle(tester);
    expect(sent.last, {'confidence': true});

    await tester.ensureVisible(find.byKey(const ValueKey('start-discussion')));
    await tester.tap(find.byKey(const ValueKey('start-discussion')));
    await settle(tester);
    expect(sent.last, {'action': 'discuss', 'discussion_sec': 120});
    expect(find.byKey(const ValueKey('verdict-understood_after_discussion')), findsOneWidget);
    expect(find.byKey(const ValueKey('rounds-chart')), findsOneWidget);
    // Between the votes the question is still open: how they moved shows, not which one is right nor how many were.
    expect(find.text('A 40% → 90%'), findsOneWidget);
    expect(find.byKey(const ValueKey('transitions')), findsNothing);
    expect(find.byKey(const ValueKey('quadrants')), findsNothing);
    await tester.ensureVisible(find.byKey(const ValueKey('live-toggle-key')));
    await tester.tap(find.byKey(const ValueKey('live-toggle-key')));
    await settle(tester);
    expect(find.text('A ✓ 40% → 90%'), findsOneWidget);
    expect(find.byKey(const ValueKey('transitions')), findsOneWidget);
    expect(find.byKey(const ValueKey('quadrants')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('projector: no distribution between the votes; both rounds after the reveal', (tester) async {
    final api = await signedInApi({
      ...activityRoutes(
        activity: activityJson(status: 'open'),
        stats: statsJson(o1: 3, o2: 1),
      ),
      'GET /activities/q1/learning': (o) async => json(report(twoRounds: true, result: twoRoundResult)),
    });
    await bootApp(tester, api, location: '/courses/c1/live', size: large, settle: false);
    await connectLive(tester, api, activities: [liveActivity(withKey: true)]);
    await tester.tap(find.byKey(const ValueKey('live-projector')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('projector-answering')), findsOneWidget);
    expect(find.text('3 票 · 75%'), findsNothing);

    api.live.last.push('activity.updated', seq: 2, data: state(discussionEndsAt: inMs(60000)));
    await settle(tester);
    expect(find.byKey(const ValueKey('projector-discussion')), findsOneWidget);
    expect(find.text('3 票 · 75%'), findsNothing);

    api.live.last.push('activity.updated', seq: 3, data: state(discussionEndsAt: inMs(-1000)));
    await settle(tester);
    expect(find.byKey(const ValueKey('projector-revote')), findsOneWidget);
    expect(find.text('3 票 · 75%'), findsNothing);

    api.live.last.push('activity.updated', seq: 4, data: state(revealed: true, discussionEndsAt: inMs(-1000)));
    await settle(tester);
    expect(find.text('3 票 · 75%'), findsOneWidget);
    expect(find.text('A ✓ 40% → 90%'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
