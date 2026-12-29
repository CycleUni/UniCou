// T-QST-13: single choice with "Other" — the editor switch, the student's own answer, the console's
// "Other" bar and the folded texts (never names, D-05).
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/features/activities/activity_models.dart';
import 'package:unicou_app/features/grading/grading_page.dart';
import 'package:unicou_app/features/live/vote_bars.dart';
import 'package:unicou_app/l10n/gen/app_localizations_en.dart';
import 'package:unicou_app/l10n/gen/app_localizations_zh.dart';
import 'package:unicou_app/shared/paper/paper.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';

Map<String, dynamic> otherItem() => {...itemJson(withKey: false), 'allow_other': true};

Map<String, Object?> receipt() => {
  'response_id': 'r1',
  'rev': 1,
  'accepted_at': DateTime.utc(2026, 11, 22, 2, 0, 5).millisecondsSinceEpoch,
  'ends_at': null,
  'revise_allowed': false,
};

ClassButton submitButton(WidgetTester tester) => tester.widget<ClassButton>(find.byKey(const ValueKey('submit-answer')));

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
    // Exam grading (per student) reads it with the localized "Other" label, not "no answer";
    // the answer-list summary follows the same locale (Chinese UI shows Chinese, English unchanged).
    expect(answerSummaryOrEmpty(AppLocalizationsZh(), a, item), '其他：自己的想法');
    expect(answerSummary(a, item, otherText: AppLocalizationsZh().liveOtherWithText), '其他：自己的想法');
    expect(answerSummary(a, item, otherText: AppLocalizationsEn().liveOtherWithText), 'Other: 自己的想法');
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
    expect(tester.widget<ClassResult>(find.byKey(const ValueKey('bar-2'))).mine, isTrue);
    expect(find.textContaining('其他：騎腳踏車'), findsOneWidget);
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

  testWidgets('editor: no "Other" on an exam (a free answer cannot be scored), even for single choice', (tester) async {
    final api = await signedInApi(activityRoutes());
    await bootApp(tester, api, location: '/courses/c1/activities/new', size: const Size(900, 1800));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('act-allow-other')), findsOneWidget);
    await tester.tap(find.text('考卷'));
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
    await tester.pump(const Duration(seconds: 3)); // the list follows within ReloadGate's gap
    await settle(tester);
    expect(responseLoads, greaterThan(loads));
    expect(find.text('「其他」的回答（1）'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  /// Responses of item i1 in pages of one: "Other" texts `texts`, paged by cursor; [calls] records the item asked for.
  Routes pagedOther(List<String> Function() texts, List<String?> calls) => {
    'GET /activities/q1/responses': (o) async {
      calls.add(o.queryParameters['item'] as String?);
      final all = texts();
      final at = int.tryParse(o.queryParameters['cursor'] as String? ?? '') ?? 0;
      return json({
        'source': 'live',
        'phase': 'open',
        'anonymous': true,
        'results': [
          if (at < all.length)
            {
              'response_id': 'r$at',
              'item_id': 'i1',
              'answer': {'options': <String>[], 'other': all[at]},
              'is_correct': null,
              'submitted_at': 1,
              'rev': 1,
            },
        ],
        'next_cursor': at + 1 < all.length ? '${at + 1}' : null,
      });
    },
  };

  Map<String, Object?> otherStats(int answered, int other) => {
    'activity_id': 'q1',
    'run_no': 1,
    'answered_count': answered,
    'roster_count': 30,
    'items': [
      {
        'item_id': 'i1',
        'type': 'single',
        'answered_count': answered,
        'option_counts': {'o1': answered - other, 'o2': 0},
        'other_count': other,
        'correct_count': null,
      },
    ],
  };

  testWidgets('console: the "Other" texts are read for that item, every page; the title counts from the statistics', (tester) async {
    var texts = ['騎腳踏車', '走路', '搭校車'];
    final calls = <String?>[];
    final api = await signedInApi({
      ...activityRoutes(
        list: [activityRow()],
        activity: {
          ...activityJson(status: 'open', anonymous: true),
          'items': [otherItem()],
        },
        anonymous: true,
      ),
      ...pagedOther(() => texts, calls),
    });
    await bootApp(tester, api, location: '/courses/c1/live', size: const Size(1280, 900), settle: false);
    await connectLive(
      tester,
      api,
      activities: [
        liveActivity(anonymous: true, answered: 0, items: [otherItem()]),
      ],
    );
    api.live.last.push('stats.update', seq: 2, data: otherStats(4, 3));
    await settle(tester);
    // The statistics say 3 even before (and whatever) the texts load.
    expect(find.text('「其他」的回答（3）'), findsOneWidget);
    expect(calls.where((c) => c == 'i1').length, greaterThanOrEqualTo(3)); // three pages of i1
    await tester.tap(find.byKey(const ValueKey('other-answers-toggle')));
    await settle(tester);
    for (final t in texts) {
      expect(find.text(t), findsOneWidget);
    }
    // One student switches away from "Other": same answer count, the texts follow.
    texts = ['騎腳踏車', '走路'];
    api.live.last.push('stats.update', seq: 3, data: otherStats(4, 2));
    await tester.pump(const Duration(seconds: 3)); // the list follows within ReloadGate's gap
    await settle(tester);
    expect(find.text('「其他」的回答（2）'), findsOneWidget);
    expect(find.text('搭校車'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('projector: the "Other" texts of every page, and they follow a switch to or from "Other"', (tester) async {
    var texts = ['騎腳踏車', '走路'];
    final calls = <String?>[];
    final api = await signedInApi({
      ...activityRoutes(
        activity: {
          ...activityJson(status: 'open', anonymous: true, revealed: true),
          'items': [otherItem()],
        },
        anonymous: true,
      ),
      ...pagedOther(() => texts, calls),
    });
    await bootApp(tester, api, location: '/courses/c1/live', size: const Size(1280, 900), settle: false);
    await connectLive(
      tester,
      api,
      activities: [
        liveActivity(anonymous: true, revealed: true, answered: 0, items: [otherItem()]),
      ],
    );
    await tester.tap(find.byKey(const ValueKey('live-projector')));
    await tester.pumpAndSettle();
    api.live.last.push('stats.update', seq: 2, data: otherStats(3, 2));
    await settle(tester);
    expect(find.text('「其他」的回答（2）'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('other-answers-toggle')));
    await settle(tester);
    expect(find.text('騎腳踏車'), findsOneWidget);
    expect(find.text('走路'), findsOneWidget); // the second page
    // A revision to "Other" (answer count unchanged): the new text shows.
    texts = ['騎腳踏車', '走路', '搭校車'];
    api.live.last.push('stats.update', seq: 3, data: otherStats(3, 3));
    await settle(tester);
    expect(find.text('搭校車'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
