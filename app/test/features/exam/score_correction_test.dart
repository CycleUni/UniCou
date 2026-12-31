import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/features/activities/activity_models.dart';
import 'package:unicou_app/features/exam/score_correction_page.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';
import 'exam_fixtures.dart';

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.ensureVisible(find.byKey(ValueKey(key)));
  await tester.tap(find.byKey(ValueKey(key)));
  await tester.pumpAndSettle();
}

Map<String, dynamic> _preview({bool replace = false}) => {
  'digest': replace ? 'd2' : 'd1',
  'no_change': false,
  'roster_frozen': true,
  'revealed': true,
  'pending_windows': 0,
  'counts': {'papers': 2, 'answered': 2, 'blank': 0, 'changed': replace ? 2 : 1, 'up': replace ? 2 : 1, 'down': 0},
  'students': [
    {'user_id': 's1', 'display_name': '學生甲', 'student_no': 'A001', 'item_before': 0, 'item_after': 5, 'total_before': 0, 'total_after': 5},
    {
      'user_id': 's2',
      'display_name': '學生乙',
      'student_no': null,
      'item_before': 1,
      'item_after': replace ? 5 : 1,
      'total_before': 1,
      'total_after': replace ? 5 : 1,
      'manual': {'response_id': 'r2', 'score': 1, 'corrected': 5, 'replace': replace},
    },
  ],
};

Map<String, dynamic> _record() => {
  'id': 'c1',
  'item_no': 1,
  'op': 'full_credit',
  'reason': '題目有誤',
  'actor_name': '王老師',
  'created_at': 0,
  'roster_frozen': true,
  'changes': <Object>[],
};

void main() {
  test('which corrections a question can take', () {
    expect(correctionOps(const ActivityItem(type: 'single')), ['set_key', 'add_accepted', 'full_credit']);
    expect(correctionOps(const ActivityItem(type: 'multi')), ['set_key', 'full_credit']);
    expect(correctionOps(const ActivityItem(type: 'text')), ['set_key', 'full_credit']);
    expect(correctionOps(const ActivityItem(type: 'text', correctText: 'a')), ['set_key', 'add_accepted', 'full_credit']);
    expect(correctionOps(const ActivityItem(type: 'text', requireImage: true)), ['full_credit']);
  });

  testWidgets('on a phone the chosen page of the row is scrolled into view', (tester) async {
    final api = await signedInApi({
      ...activityRoutes(),
      'GET /activities/q1': (o) async => json(examJson(status: 'closed', items: [examItem('i1')])),
      'GET /activities/q1/answer-patterns': (o) async => json(const <String, Object?>{}),
    });
    await bootApp(tester, api, location: '/courses/c1/activities/q1/answer-patterns', size: const Size(320, 800));
    final chip = tester.getRect(find.byKey(const ValueKey('act-nav-answer-patterns')));
    expect(chip.left, greaterThanOrEqualTo(0));
    expect(chip.right, lessThanOrEqualTo(320));
  });

  testWidgets('preview writes nothing; applying needs a reason and the frozen-roster tick, and sends what was previewed', (tester) async {
    final previews = <Map<String, dynamic>>[];
    final applied = <Map<String, dynamic>>[];
    String? sentKey;
    var done = false;
    final api = await signedInApi({
      ...activityRoutes(),
      'GET /activities/q1': (o) async => json(examJson(status: 'closed', items: [examItem('i1')])),
      'GET /activities/q1/corrections': (o) async => json({
        'results': [if (done) _record()],
      }),
      'POST /activities/q1/items/i1/corrections:preview': (o) async {
        final body = bodyOf(o);
        previews.add(body);
        return json(_preview(replace: (body['override_manual'] as List).isNotEmpty));
      },
      'POST /activities/q1/items/i1/corrections': (o) async {
        applied.add(bodyOf(o));
        sentKey = o.headers['Idempotency-Key'] as String?;
        done = true;
        return json({'correction': _record(), 'replayed': false});
      },
    });
    await bootApp(tester, api, location: '/courses/c1/activities/q1/corrections', size: const Size(900, 2400));
    expect(find.byKey(const ValueKey('corr-history-empty')), findsOneWidget);
    expect(find.byKey(const ValueKey('corr-apply')), findsNothing);

    await tester.tap(find.descendant(of: find.byKey(const ValueKey('corr-op')), matching: find.text('整題給滿分')));
    await tester.pumpAndSettle();
    await _tap(tester, 'corr-preview');
    expect(previews.single, {
      'change': {'op': 'full_credit'},
      'override_manual': <Object>[],
    });
    expect(applied, isEmpty);
    expect(find.text('2 份考卷中，1 人的分數將變動（加分 1 人、減分 0 人）'), findsOneWidget);
    expect(find.text('學生甲 A001：總分 0 → 5'), findsOneWidget);

    // Replacing a hand grade is a different proposal: it is previewed again.
    await _tap(tester, 'corr-manual-s2');
    expect(previews.last['override_manual'], ['r2']);
    expect(find.text('學生乙：總分 1 → 5'), findsOneWidget);

    UButton apply() => tester.widget<UButton>(find.byKey(const ValueKey('corr-apply')));
    await tester.enterText(find.byKey(const ValueKey('corr-reason')), '題目有誤');
    await tester.pumpAndSettle();
    expect(apply().onPressed, isNull);
    await _tap(tester, 'corr-frozen-ack');
    expect(apply().onPressed, isNotNull);
    await _tap(tester, 'corr-apply');
    await _tap(tester, 'corr-confirm');
    expect(applied.single, {
      'change': {'op': 'full_credit'},
      'override_manual': ['r2'],
      'reason': '題目有誤',
      'digest': 'd2',
      'acknowledge_frozen': true,
    });
    expect(sentKey, isNotEmpty);
    expect(find.byKey(const ValueKey('corr-history-c1')), findsOneWidget);
    expect(find.byKey(const ValueKey('corr-apply')), findsNothing);
  });

  testWidgets('changing a single-choice key sends one option; a stale preview shows why', (tester) async {
    Map<String, dynamic>? preview;
    final api = await signedInApi({
      ...activityRoutes(),
      'GET /activities/q1': (o) async => json(examJson(status: 'closed', items: [examItem('i1')])),
      'GET /activities/q1/corrections': (o) async => json({'results': <Object>[]}),
      'POST /activities/q1/items/i1/corrections:preview': (o) async {
        preview = bodyOf(o);
        return FakeResponse.error(409, 'exam.errCorrectionStale');
      },
    });
    await bootApp(tester, api, location: '/courses/c1/activities/q1/corrections', size: const Size(900, 2400));
    await _tap(tester, 'corr-option-1');
    await _tap(tester, 'corr-preview');
    expect(preview!['change'], {
      'op': 'set_key',
      'option_ids': ['i1b'],
    });
    expect(find.text('作答或成績在試算後有變動，請重新試算'), findsOneWidget);
  });

  Future<List<Map<String, dynamic>>> open(
    WidgetTester tester,
    Future<FakeResponse> Function(Map<String, dynamic> body) preview, {
    Map<String, dynamic>? item,
  }) async {
    final applied = <Map<String, dynamic>>[];
    final api = await signedInApi({
      ...activityRoutes(),
      'GET /activities/q1': (o) async => json(examJson(status: 'closed', items: [item ?? examItem('i1')])),
      'GET /activities/q1/corrections': (o) async => json(const {'results': <Object>[]}),
      'POST /activities/q1/items/i1/corrections:preview': (o) async => preview(bodyOf(o)),
      'POST /activities/q1/items/i1/corrections': (o) async {
        applied.add(bodyOf(o));
        return json({'correction': _record(), 'replayed': false});
      },
    });
    await bootApp(tester, api, location: '/courses/c1/activities/q1/corrections', size: const Size(900, 2400));
    return applied;
  }

  testWidgets('the typed key is locked while its preview is on the way, so the preview shown is the one of what is shown', (tester) async {
    final gate = Completer<void>();
    await open(
      tester,
      (body) async {
        await gate.future;
        return json(_preview());
      },
      item: {
        ...examItem('i1', type: 'text'),
        'correct_text': 'a',
      },
    );
    UTextField field() => tester.widget<UTextField>(find.byKey(const ValueKey('corr-text')));
    await tester.tap(find.byKey(const ValueKey('corr-preview')));
    await tester.pump();
    expect(field().enabled, isFalse);
    gate.complete();
    await tester.pumpAndSettle();
    expect(field().enabled, isTrue);
    expect(find.byKey(const ValueKey('corr-summary')), findsOneWidget);
  });

  testWidgets('a replacement that could not be previewed is not applied: the tick goes back to what is on screen', (tester) async {
    final applied = await open(tester, (body) async {
      return (body['override_manual'] as List).isEmpty ? json(_preview()) : FakeResponse.error(503, 'common.errUnavailable');
    });
    await tester.tap(find.descendant(of: find.byKey(const ValueKey('corr-op')), matching: find.text('整題給滿分')));
    await tester.pumpAndSettle();
    await _tap(tester, 'corr-preview');
    await _tap(tester, 'corr-manual-s2');
    expect(tester.widget<UCheckRow>(find.byKey(const ValueKey('corr-manual-s2'))).value, isFalse);
    await tester.enterText(find.byKey(const ValueKey('corr-reason')), '題目有誤');
    await tester.pumpAndSettle();
    await _tap(tester, 'corr-frozen-ack');
    await _tap(tester, 'corr-apply');
    await _tap(tester, 'corr-confirm');
    expect(applied.single['override_manual'], <Object>[]);
  });

  testWidgets('appeals: a refusal needs a reason, and accepting leads to grading (SDD §22.58.7)', (tester) async {
    final answers = <Map<String, dynamic>>[];
    final api = await signedInApi({
      ...activityRoutes(),
      'GET /activities/q1/appeals': (o) async => json({
        'enabled': true,
        'results': [
          {
            'id': 'p1',
            'item_id': 'i1',
            'item_no': 1,
            'display_name': '學生甲',
            'category': 'grading',
            'text': '請再看一次第二行的說明內容。',
            'status': answers.isEmpty ? 'open' : 'accepted',
          },
        ],
      }),
      'PATCH /activities/q1/appeals/p1': (o) async {
        answers.add(bodyOf(o));
        return json({'id': 'p1', 'status': 'accepted'});
      },
    });
    await bootApp(tester, api, location: '/courses/c1/activities/q1/appeals', size: const Size(360, 900));
    await tester.tap(find.byKey(const ValueKey('appeal-reject-0')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('appeal-answer-send')));
    await tester.pumpAndSettle();
    expect(answers, isEmpty);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('appeal-accept-0')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('appeal-answer-send')));
    await tester.pumpAndSettle();
    expect(answers.single, {'decision': 'accepted', 'text': ''});
    expect(find.byKey(const ValueKey('appeal-accept-0')), findsNothing);
    expect(find.byKey(const ValueKey('appeal-grade-0')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets("the exam's page shows the appeals while one waits, else only in the menu (SDD §22.58.7)", (tester) async {
    var status = 'open';
    final api = await signedInApi({
      ...activityRoutes(),
      'GET /activities/q1': (o) async => json(examJson(status: 'closed', items: [examItem('i1')])),
      'GET /activities/q1/appeals': (o) async => json({
        'enabled': true,
        'results': [
          {'id': 'p1', 'item_id': 'i1', 'item_no': 1, 'display_name': '學生甲', 'category': 'key', 'text': '請再看一次這一題。', 'status': status},
        ],
      }),
    });
    await bootApp(tester, api, location: '/courses/c1/activities/q1', size: const Size(360, 900));
    expect(find.text('申訴（1）'), findsOneWidget);
    status = 'accepted';
    await _tap(tester, 'exam-appeals');
    expect(find.byKey(const ValueKey('act-nav-appeals')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await bootApp(tester, api, location: '/courses/c1/activities/q1', size: const Size(360, 900));
    expect(find.byKey(const ValueKey('exam-appeals')), findsNothing);
    await _tap(tester, 'act-more');
    expect(find.byKey(const ValueKey('exam-appeals')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('published versions: the first one says no count (SDD §22.58.5)', (tester) async {
    final api = await signedInApi({
      ...activityRoutes(),
      'GET /activities/q1': (o) async => json(examJson(status: 'closed', items: [examItem('i1')])),
      'GET /activities/q1/corrections': (o) async => json({
        'results': <Object>[],
        'versions': [
          {'version_no': 2, 'reason': 'corrected', 'actor_name': '王老師', 'created_at': 0, 'changed': 3},
          {'version_no': 1, 'reason': 'corrected', 'actor_name': null, 'created_at': 0, 'changed': null},
        ],
      }),
    });
    await bootApp(tester, api, location: '/courses/c1/activities/q1/corrections', size: const Size(360, 2400));
    expect(find.text('第 2 版 · 更正 · 3 份有變動'), findsOneWidget);
    expect(find.text('第 1 版 · 更正'), findsOneWidget);
    expect(find.byKey(const ValueKey('score-version-export-1')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
