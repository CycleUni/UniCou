import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/features/activities/activity_models.dart';
import 'package:unicou_app/features/question_types/numeric.dart';
import 'package:unicou_app/features/question_types/numeric_editor.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';

Map<String, dynamic> _item(String prompt, {bool pending = false}) => {
  'id': 'i1',
  'type': 'numeric',
  'prompt': prompt,
  'max_chars': 1000,
  'require_image': false,
  'media_file_id': null,
  'options': <Object>[],
  if (pending) 'pending_values': true,
};

const _spec = {
  'variables': [
    {'name': 'a', 'min': 1.0, 'max': 9.0, 'step': 0.5, 'decimals': 1},
  ],
  'formula': 'a * 2',
  'tolerance': {'mode': 'rel', 'value': 0.05},
};

void main() {
  test('answers read the way the server writes them, and are sent without the values', () {
    final a = Answer.fromJson({
      'number': 12,
      'vars': {'a': 6},
    });
    expect(a.toJson(), {'number': 12.0});
    expect(numberSummary(a.number!, a.vars), '12 (a=6)');
    expect(parseNumber(' -2.5e1 '), -25);
    expect(parseNumber('12 m'), isNull);
    expect(parseNumber('Infinity'), isNull);
    expect(templateText('m = {{ m }} kg'), 'm = ⟨m⟩ kg');
  });

  test('the editor draft gives back the definition it was given (percent shown, fraction sent)', () {
    final draft = NumericDraft(_spec);
    expect(draft.tolerance.text, '5');
    expect(draft.toJson(), _spec);
    draft.dispose();
  });

  testWidgets('a student reads their own version over REST and sends a number', (tester) async {
    Map<String, dynamic>? sent;
    final api = await signedInApi({
      ...activityRoutes(
        role: 'student',
        activity: {
          ...activityJson(status: 'open', withKey: false),
          'items': [_item('Double 3.5')],
        },
      ),
      'GET /activities/q1/my-response': (o) async => json({'source': 'live', 'phase': 'open', 'run_no': 1, 'results': <Object>[]}),
      'POST /activities/q1/responses': (o) async {
        sent = bodyOf(o);
        return json({'response_id': 'r1', 'rev': 1, 'accepted_at': 1, 'ends_at': null, 'revise_allowed': false});
      },
    }, me: meJson(id: 's1', role: 'student'));
    await bootApp(tester, api, location: '/courses/c1/live', settle: false);
    await connectLive(
      tester,
      api,
      activities: [
        liveActivity(items: [_item('Double {{a}}', pending: true)]),
      ],
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Double 3.5', findRichText: true), findsOneWidget);
    expect(find.textContaining('{{a}}', findRichText: true), findsNothing);
    await tester.enterText(find.byKey(const ValueKey('answer-number')), 'seven');
    await tester.pump();
    expect(find.text('請輸入數字'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('answer-number')), '7');
    await tester.pump();
    await tester.ensureVisible(find.byKey(const ValueKey('submit-answer')));
    await tester.tap(find.byKey(const ValueKey('submit-answer')));
    await tester.pumpAndSettle();
    expect(sent!['answer'], {'number': 7.0});
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('own numbers in the push: nothing is read over REST', (tester) async {
    final routes = activityRoutes(
      role: 'student',
      activity: activityJson(status: 'open', withKey: false),
    );
    routes['GET /activities/q1/my-response'] = (o) async => json({'source': 'live', 'phase': 'open', 'run_no': 1, 'results': <Object>[]});
    final api = await signedInApi(
      routes,
      me: meJson(id: 's1', role: 'student'),
    );
    await bootApp(tester, api, location: '/courses/c1/live', settle: false);
    final activity = liveActivity(items: [_item('Double 4.5')]);
    await connectLive(tester, api, activities: [activity]);
    await tester.pumpAndSettle();
    expect(find.textContaining('Double 4.5', findRichText: true), findsOneWidget);
    expect(find.byKey(const ValueKey('answer-number')), findsOneWidget);
    expect(api.calls('GET', '/activities/q1'), isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('editor on a phone: write a formula and preview three versions', (tester) async {
    Map<String, dynamic>? asked;
    final api = await signedInApi({
      ...activityRoutes(),
      'POST /courses/c1/numeric-preview': (o) async {
        asked = bodyOf(o);
        return json({
          'samples': [
            for (final n in [1, 2, 3])
              {
                'values': {'a': n},
                'prompt': 'Double $n',
                'answer': n * 2,
              },
          ],
        });
      },
    });
    await bootApp(tester, api, location: '/courses/c1/activities/new', size: const Size(360, 2400));
    final type = find.descendant(of: find.byKey(const ValueKey('act-type')), matching: find.text('數值'));
    await tester.ensureVisible(type);
    await tester.tap(type);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('act-prompt')), 'Double {{a}}');
    await tester.ensureVisible(find.byKey(const ValueKey('numeric-formula')));
    await tester.enterText(find.byKey(const ValueKey('numeric-formula')), 'a * 2');
    await tester.ensureVisible(find.byKey(const ValueKey('numeric-preview')));
    await tester.tap(find.byKey(const ValueKey('numeric-preview')));
    await tester.pumpAndSettle();
    expect(asked!['prompt'], 'Double {{a}}');
    expect((asked!['numeric'] as Map)['formula'], 'a * 2');
    expect(find.byKey(const ValueKey('numeric-sample-2')), findsOneWidget);
    expect(find.text('正確答案：6'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
