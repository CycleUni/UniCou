// T-QST-13: single choice with "Other" — the editor switch, the student's own answer, the console's
// "Other" bar and the folded texts (never names, D-05).
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/features/activities/activity_models.dart';
import 'package:unicou_app/features/grading/grading_page.dart';
import 'package:unicou_app/l10n/gen/app_localizations_zh.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';

Map<String, dynamic> otherItem() => {...itemJson(withKey: false), 'allow_other': true};

Map<String, Object?> receipt() => {
  'response_id': 'r1',
  'rev': 1,
  'accepted_at': DateTime(2026, 11, 22, 10, 0, 5).millisecondsSinceEpoch,
  'ends_at': null,
  'revise_allowed': false,
};

UButton submitButton(WidgetTester tester) =>
    tester.widget<UButton>(find.descendant(of: find.byKey(const ValueKey('submit-answer')), matching: find.byType(UButton)));

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  test('models read and write "Other"', () {
    final item = ActivityItem.fromJson(otherItem());
    expect(item.allowOther, isTrue);
    expect(item.toInput()['allow_other'], isTrue);
    expect(ActivityItem.fromJson(itemJson()).toInput().containsKey('allow_other'), isFalse);
    final a = Answer.fromJson({'options': <String>[], 'other': '自己的想法'});
    expect(a.isOther, isTrue);
    expect(a.toJson(), {'other': '自己的想法'});
    final s = ItemStats.fromJson({
      'item_id': 'i1',
      'option_counts': {'o1': 1},
      'other_count': 2,
    });
    expect(s.otherCount, 2);
    // Exam grading (per student) reads it as "Other: …", not "no answer".
    expect(answerSummaryOrEmpty(AppLocalizationsZh(), a, item), '其他：自己的想法');
  });

  testWidgets('student: after reveal the bars mark "Other" and still show my own words', (tester) async {
    final api = await signedInApi({
      ...activityRoutes(
        role: 'student',
        activity: {
          ...activityJson(status: 'open', withKey: false),
          'items': [otherItem()],
        },
      ),
      'GET /activities/q1/my-response': (o) async => json({
        'source': 'live',
        'phase': 'closing',
        'run_no': 1,
        'results': [
          {
            'response_id': 'r1',
            'item_id': 'i1',
            'answer': {'options': <String>[], 'other': '騎腳踏車'},
            'rev': 1,
            'submitted_at': 0,
            'is_correct': null,
          },
        ],
      }),
      'GET /activities/q1/stats': (o) async => json({
        'source': 'live',
        'phase': 'closing',
        'stats': {
          'answered_count': 2,
          'roster_count': 30,
          'items': [
            {
              'item_id': 'i1',
              'type': 'single',
              'answered_count': 2,
              'option_counts': {'o1': 1, 'o2': 0},
              'other_count': 1,
              'correct_count': null,
            },
          ],
        },
      }),
    }, me: meJson(id: 's1', role: 'student'));
    await bootApp(tester, api, location: '/courses/c1/live', settle: false);
    await connectLive(
      tester,
      api,
      activities: [
        liveActivity(phase: 'closing', revealed: true, items: [otherItem()]),
      ],
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('vote-bars')), findsOneWidget);
    expect(find.text('你的選擇'), findsOneWidget);
    expect(find.text('其他：騎腳踏車'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('editor: the "Other" switch shows for single choice and is sent', (tester) async {
    Map<String, dynamic>? sent;
    final api = await signedInApi({
      ...activityRoutes(),
      'POST /courses/c1/activities': (o) async {
        sent = bodyOf(o);
        return json(activityJson(), 201);
      },
    });
    await bootApp(tester, api, location: '/courses/c1/activities/new');
    await tester.enterText(find.byKey(const ValueKey('act-prompt')), '通勤方式？');
    await tester.enterText(find.byKey(const ValueKey('opt-0')), '公車');
    await tester.enterText(find.byKey(const ValueKey('opt-1')), '捷運');
    await tester.ensureVisible(find.byKey(const ValueKey('act-allow-other')));
    await tester.tap(find.byKey(const ValueKey('act-allow-other')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('act-save')));
    await tester.tap(find.byKey(const ValueKey('act-save')));
    await tester.pumpAndSettle();
    final item = (sent!['items'] as List<dynamic>).single as Map<String, dynamic>;
    expect(item['allow_other'], isTrue);

    // Not offered for multiple choice.
    await bootApp(tester, api, location: '/courses/c1/activities/new');
    await tester.tap(find.text('多選題'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('act-allow-other')), findsNothing);
  });

  testWidgets('student: "Other" needs text, clears the options, and sends {other}', (tester) async {
    Map<String, dynamic>? sent;
    final api = await signedInApi({
      ...activityRoutes(
        role: 'student',
        activity: {
          ...activityJson(status: 'open', withKey: false),
          'items': [otherItem()],
        },
      ),
      'GET /activities/q1/my-response': (o) async => json({'source': 'live', 'phase': 'open', 'run_no': 1, 'results': <Object>[]}),
      'POST /activities/q1/responses': (o) async {
        sent = bodyOf(o);
        return json(receipt());
      },
    }, me: meJson(id: 's1', role: 'student'));
    await bootApp(tester, api, location: '/courses/c1/live', settle: false);
    await connectLive(
      tester,
      api,
      activities: [
        liveActivity(items: [otherItem()]),
      ],
    );
    await tester.tap(find.byKey(const ValueKey('option-0')));
    await tester.pump();
    expect(find.byKey(const ValueKey('answer-other')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('option-other')));
    await tester.pump();
    expect(find.byKey(const ValueKey('answer-other')), findsOneWidget);
    expect(submitButton(tester).onPressed, isNull);
    await tester.enterText(find.byKey(const ValueKey('answer-other')), '  騎腳踏車  ');
    await tester.pump();
    expect(submitButton(tester).onPressed, isNotNull);
    await tester.tap(find.byKey(const ValueKey('submit-answer')));
    await tester.pumpAndSettle();
    expect(sent, {
      'item_id': 'i1',
      'answer': {'other': '騎腳踏車'},
    });
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('console: an "Other" bar with its count; the texts fold open without names', (tester) async {
    var responseLoads = 0;
    var revised = false;
    final api = await signedInApi({
      ...activityRoutes(
        list: [activityRow()],
        activity: {
          ...activityJson(status: 'open', anonymous: true),
          'items': [otherItem()],
        },
        anonymous: true,
        responses: [
          {
            'response_id': 'r1',
            'item_id': 'i1',
            'answer': {'options': <String>[], 'other': '騎腳踏車'},
            'is_correct': null,
            'submitted_at': 1,
            'rev': 1,
          },
        ],
      ),
      'GET /activities/q1/responses': (o) async {
        responseLoads++;
        return json({
          'source': 'live',
          'phase': 'open',
          'anonymous': true,
          'results': [
            if (!revised)
              {
                'response_id': 'r1',
                'item_id': 'i1',
                'answer': {'options': <String>[], 'other': '騎腳踏車'},
                'is_correct': null,
                'submitted_at': 1,
                'rev': 1,
              },
          ],
          'next_cursor': null,
        });
      },
    });
    await bootApp(tester, api, location: '/courses/c1/live', size: const Size(1280, 900), settle: false);
    await connectLive(
      tester,
      api,
      activities: [
        liveActivity(anonymous: true, answered: 0, items: [otherItem()]),
      ],
    );
    api.live.last.push(
      'stats.update',
      seq: 2,
      data: {
        'activity_id': 'q1',
        'run_no': 1,
        'answered_count': 2,
        'roster_count': 30,
        'items': [
          {
            'item_id': 'i1',
            'type': 'single',
            'answered_count': 2,
            'option_counts': {'o1': 1, 'o2': 0},
            'other_count': 1,
            'correct_count': null,
          },
        ],
      },
    );
    await settle(tester);
    expect(find.text('其他'), findsWidgets);
    expect(find.text('1 票 · 50%'), findsNWidgets(2));
    expect(find.text('「其他」的回答（1）'), findsOneWidget);
    expect(find.byKey(const ValueKey('other-answer-0')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('other-answers-toggle')));
    await settle(tester);
    expect(find.descendant(of: find.byKey(const ValueKey('other-answer-0')), matching: find.text('騎腳踏車')), findsOneWidget);

    // A revision from "Other" to an option keeps the answer count; the texts still follow.
    final loads = responseLoads;
    revised = true;
    api.live.last.push(
      'stats.update',
      seq: 3,
      data: {
        'activity_id': 'q1',
        'run_no': 1,
        'answered_count': 2,
        'roster_count': 30,
        'items': [
          {
            'item_id': 'i1',
            'type': 'single',
            'answered_count': 2,
            'option_counts': {'o1': 2, 'o2': 0},
            'other_count': 0,
            'correct_count': null,
          },
        ],
      },
    );
    await settle(tester);
    expect(responseLoads, greaterThan(loads));
    expect(find.text('「其他」的回答（1）'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
