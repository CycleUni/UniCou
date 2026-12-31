import 'dart:convert';

import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unicou_app/core/theme/app_icons.dart';
import 'package:unicou_app/features/exam/exam_draft_store.dart';
import 'package:unicou_app/shared/forms/error_banner.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';
import 'exam_fixtures.dart';

final _now = DateTime.now().millisecondsSinceEpoch;

/// The student's own order (shuffled by the server): the text item first.
final _studentItems = [examItem('i2', type: 'text', prompt: '說明理由', withKey: false), examItem('i1', prompt: '1+1=?', withKey: false)];

Map<String, Object?> mine(List<Map<String, Object?>> results, {Map<String, Object?>? submission}) => {
  'source': 'live',
  'phase': 'open',
  'run_no': 1,
  'answer_mode': 'individual',
  'submission': submission ?? submissionJson(),
  'results': results,
};

Future<FakeApi> studentApi(Routes extra, {Map<String, dynamic>? exam}) => signedInApi({
  ...activityRoutes(role: 'student'),
  'GET /activities/q1': (o) async =>
      json(exam ?? examJson(student: true, items: _studentItems, endsAt: _now + 600000, mySubmission: submissionJson())),
  'GET /activities/q1/my-response': (o) async => json(mine(const [])),
  'GET /activities/q1/draft': (o) async => json({'draft': null}),
  ...extra,
}, me: meJson(id: 's1', role: 'student'));

Map<String, dynamic> liveExam({int? endsAt, bool allowRevise = false}) => liveActivity(
  kind: 'exam',
  endsAt: endsAt ?? _now + 600000,
  allowRevise: allowRevise,
  items: [
    examItem('i1', withKey: false),
    examItem('i2', type: 'text', withKey: false),
  ],
);

Future<void> openLive(WidgetTester tester, FakeApi api, List<Object> activities, {List<Override> extra = const []}) async {
  await bootApp(tester, api, location: '/courses/c1/exam/q1', settle: false, size: const Size(600, 1600), extra: extra);
  await connectLive(tester, api, activities: activities);
}

Future<void> tapKey(WidgetTester tester, String key) async {
  await tester.ensureVisible(find.byKey(ValueKey(key)));
  await tester.tap(find.byKey(ValueKey(key)));
  await tester.pumpAndSettle();
}

Future<Map<String, dynamic>?> draftOf(String aid) async {
  final raw = (await SharedPreferences.getInstance()).getString('uc_exam_draft_s1_$aid');
  return raw == null ? null : jsonDecode(raw) as Map<String, dynamic>;
}

Map<String, Object?> receipt() => {
  'submission_id': 'sub1',
  'rev': 1,
  'accepted_at': DateTime.utc(2026, 11, 22, 2, 5).millisecondsSinceEpoch,
  'ends_at': null,
  'revise_allowed': false,
  'group_id': null,
  'answers': [
    {'item_id': 'i1', 'response_id': 'r1', 'rev': 1},
    {'item_id': 'i2', 'response_id': 'r2', 'rev': 1},
  ],
};

/// A draft store whose writes can be made to fail (a full or blocked device).
class _FlakyStore extends ExamDraftStore {
  bool ok = true;

  @override
  Future<bool> save(String userId, String activityId, ExamDraft draft) async => ok;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('a paper that is over is read once, with my answers', (tester) async {
    final api = await studentApi(
      const {},
      exam: examJson(student: true, status: 'closed', items: _studentItems, mySubmission: submissionJson()),
    );
    await openLive(tester, api, const []);
    await tester.pumpAndSettle();
    expect(find.text('說明理由'), findsOneWidget);
    expect(api.calls('GET', '/activities/q1'), hasLength(1));
    expect(api.calls('GET', '/activities/q1/my-response'), hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a numeric item shows my version from my paper, not the pushed template, and hands in a number (P1-6)', (tester) async {
    Map<String, dynamic>? sent;
    final api = await studentApi(
      {
        'POST /activities/q1/submission': (o) async {
          sent = bodyOf(o);
          return json(receipt());
        },
      },
      exam: examJson(
        student: true,
        items: [examItem('i1', type: 'numeric', prompt: 'Double 3.5', withKey: false)],
        endsAt: _now + 600000,
        mySubmission: submissionJson(),
      ),
    );
    await openLive(tester, api, [
      liveActivity(
        kind: 'exam',
        endsAt: _now + 600000,
        items: [
          {...examItem('i1', type: 'numeric', prompt: 'Double {{a}}', withKey: false), 'pending_values': true},
        ],
      ),
    ]);
    await tester.pumpAndSettle();
    expect(find.textContaining('Double 3.5', findRichText: true), findsOneWidget);
    expect(find.textContaining('{{a}}', findRichText: true), findsNothing);
    await tester.enterText(find.byKey(const ValueKey('exam-number')), '7');
    await tester.pumpAndSettle();
    await tapKey(tester, 'exam-submit');
    await tapKey(tester, 'exam-hand-in');
    expect(sent!['answers'], [
      {
        'item_id': 'i1',
        'answer': {'number': 7.0},
      },
    ]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('answer in my order, draft saved per change, confirm, hand in; a 503 retries with the same key (S-EXAM-01)', (tester) async {
    final bodies = <Map<String, dynamic>>[];
    final api = await studentApi({
      'POST /activities/q1/submission': (o) async {
        bodies.add(bodyOf(o));
        return bodies.length == 1 ? FakeResponse.error(503, 'common.errUnavailable') : json(receipt());
      },
    });
    await openLive(tester, api, [liveExam()]);
    // Items come in the student's order from GET /activities/{aid}, with points.
    expect(tester.widget<Text>(find.byKey(const ValueKey('exam-prompt'))).data, '說明理由');
    expect(tester.widget<Text>(find.byKey(const ValueKey('item1-exam-prompt'))).data, '1+1=?');
    expect(find.text('考卷 · 2 題 · 滿分 10'), findsOneWidget);
    expect(find.byKey(const ValueKey('countdown')), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('exam-text')), '因為 1+1=2');
    await tester.pumpAndSettle();
    // Written once the typing pauses, not on every keystroke.
    expect(await draftOf('q1'), isNull);
    await tester.pump(const Duration(milliseconds: 500));
    expect((await draftOf('q1'))!['answers'], {
      'i2': {'text': '因為 1+1=2'},
    });
    await tapKey(tester, 'item1-exam-option-0');
    await tester.pump(const Duration(milliseconds: 500));
    expect((await draftOf('q1'))!['answers'], {
      'i2': {'text': '因為 1+1=2'},
      'i1': {
        'options': ['i1a'],
      },
    });

    await tapKey(tester, 'exam-submit');
    expect(find.byKey(const ValueKey('exam-review')), findsOneWidget);
    expect(find.textContaining('已作答 2 / 2 題'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('exam-hand-in')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();

    final calls = api.calls('POST', '/activities/q1/submission');
    expect(calls, hasLength(2));
    expect(calls[0].headers['Idempotency-Key'], isA<String>());
    expect(calls[1].headers['Idempotency-Key'], calls[0].headers['Idempotency-Key']);
    expect(bodies.last['answers'], [
      {
        'item_id': 'i2',
        'answer': {'text': '因為 1+1=2'},
      },
      {
        'item_id': 'i1',
        'answer': {
          'options': ['i1a'],
        },
      },
    ]);
    expect(find.byKey(const ValueKey('exam-submitted')), findsOneWidget);
    expect(find.text('已交卷'), findsOneWidget);
    expect(find.text('10:05:00'), findsOneWidget);
    expect(find.byKey(const ValueKey('exam-submit')), findsNothing);
    expect(await draftOf('q1'), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the answer bar says when the draft was saved on this device, and warns when it could not be', (tester) async {
    final store = _FlakyStore();
    final api = await studentApi(const {});
    await openLive(tester, api, [liveExam()], extra: [examDraftStoreProvider.overrideWithValue(store)]);
    expect(find.byKey(const ValueKey('exam-draft-saved')), findsNothing);
    await tester.enterText(find.byKey(const ValueKey('exam-text')), '寫了一些');
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();
    expect(find.byKey(const ValueKey('exam-draft-saved')), findsOneWidget);
    expect(find.textContaining('已儲存'), findsOneWidget);
    expect(find.byKey(const ValueKey('exam-draft-failed')), findsNothing);
    store.ok = false;
    await tester.enterText(find.byKey(const ValueKey('exam-text')), '寫了更多');
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();
    expect(find.byKey(const ValueKey('exam-draft-failed')), findsOneWidget);
    expect(find.textContaining('無法備份'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the paper goes to the server as a draft every minute while it changes, best effort and in order', (tester) async {
    final bodies = <Map<String, dynamic>>[];
    final api = await studentApi({
      'PUT /activities/q1/draft': (o) async {
        bodies.add(bodyOf(o));
        // A refused or failed draft never reaches the student.
        return bodies.length == 1 ? FakeResponse.error(503, 'common.errUnavailable') : json({'saved': 1});
      },
    });
    await openLive(tester, api, [liveExam()]);
    await tester.enterText(find.byKey(const ValueKey('exam-text')), '先寫這些');
    await tester.pump(const Duration(seconds: 61));
    expect(bodies, hasLength(1));
    expect(bodies.single['answers'], [
      {
        'item_id': 'i2',
        'answer': {'text': '先寫這些'},
      },
    ]);
    // Failed: tried again sooner than that, with a newer seq; the page never showed an error.
    await tester.pump(const Duration(seconds: 24));
    expect(bodies, hasLength(2));
    expect(bodies[1]['seq'] as int, greaterThan(bodies[0]['seq'] as int));
    expect(tester.widget<ErrorBanner>(find.byType(ErrorBanner)).error, isNull);
    // Nothing changed since: nothing more is sent.
    await tester.pump(const Duration(seconds: 120));
    expect(bodies, hasLength(2));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('after the hand-in no draft goes out, and a refused one is not sent again', (tester) async {
    final api = await studentApi({
      'POST /activities/q1/submission': (o) async => json(receipt()),
      'PUT /activities/q1/draft': (o) async => FakeResponse.error(409, 'live.errClosed'),
    });
    await openLive(tester, api, [liveExam()]);
    int sent() => api.calls('PUT', '/activities/q1/draft').length;
    await tester.enterText(find.byKey(const ValueKey('exam-text')), '因為');
    await tester.pump(const Duration(seconds: 100));
    expect(sent(), 1);
    await tester.enterText(find.byKey(const ValueKey('exam-text')), '因為 1+1=2');
    await tapKey(tester, 'exam-submit');
    await tester.tap(find.byKey(const ValueKey('exam-hand-in')));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('已交卷'), findsOneWidget);
    expect(find.text('10:05:00'), findsOneWidget);
    final before = sent();
    await tester.pump(const Duration(seconds: 100));
    expect(sent(), before);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('going back from the review sends nothing; unanswered items are counted', (tester) async {
    final api = await studentApi(const {});
    await openLive(tester, api, [liveExam()]);
    await tapKey(tester, 'item1-exam-option-1');
    await tapKey(tester, 'exam-submit');
    expect(find.textContaining('尚有 1 題未作答'), findsOneWidget);
    expect(find.textContaining('交卷後無法再修改答案'), findsOneWidget);
    await tapKey(tester, 'exam-review-back');
    expect(find.byKey(const ValueKey('exam-review')), findsNothing);
    expect(api.calls('POST', '/activities/q1/submission'), isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a draft of this student and run is restored after a reload', (tester) async {
    SharedPreferences.setMockInitialValues({
      'uc_exam_draft_s1_q1': jsonEncode({
        'user': 's1',
        'run': 1,
        'at': 0,
        'answers': {
          'i2': {'text': '草稿內容'},
          'i1': {
            'options': ['i1b'],
          },
        },
      }),
    });
    final api = await studentApi(const {});
    await openLive(tester, api, [liveExam()]);
    expect(find.byKey(const ValueKey('exam-draft-restored')), findsOneWidget);
    expect(find.text('草稿內容'), findsOneWidget);
    final card = tester.widget<UCard>(find.descendant(of: find.byKey(const ValueKey('item1-exam-option-1')), matching: find.byType(UCard)));
    expect(card.color, isNotNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('another account\'s draft is not restored (and is not this account\'s to remove)', (tester) async {
    SharedPreferences.setMockInitialValues({
      'uc_exam_draft_someone-else_q1': jsonEncode({
        'user': 'someone-else',
        'run': 1,
        'answers': {
          'i2': {'text': '別人的答案'},
        },
      }),
    });
    final api = await studentApi(const {});
    await openLive(tester, api, [liveExam()]);
    expect(find.text('別人的答案'), findsNothing);
    expect(find.byKey(const ValueKey('exam-draft-restored')), findsNothing);
    expect(await draftOf('q1'), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('time up: the paper is handed in without asking', (tester) async {
    final api = await studentApi({'POST /activities/q1/submission': (o) async => json(receipt())});
    await openLive(tester, api, [liveExam()]);
    await tester.enterText(find.byKey(const ValueKey('exam-text')), '來不及了');
    await tester.pump();
    // The end is set only now: opening and typing can take long on a busy machine.
    final endsAt = DateTime.now().millisecondsSinceEpoch + 400;
    api.live.last.push('activity.updated', seq: 2, data: {'activity_id': 'q1', 'run_no': 1, 'ends_at': endsAt});
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 500)));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('exam-review')), findsNothing);
    expect(api.calls('POST', '/activities/q1/submission'), hasLength(1));
    expect(find.byKey(const ValueKey('exam-submitted')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('handed in is final, also when an older server still says it can be revised', (tester) async {
    final api = await studentApi({
      'GET /activities/q1/my-response': (o) async => json(
        mine([
          {
            'response_id': 'r2',
            'item_id': 'i2',
            'answer': {'text': '第一版'},
            'rev': 1,
            'submitted_at': _now,
          },
        ], submission: submissionJson(status: 'submitted', submittedAt: DateTime.utc(2026, 11, 22, 2, 1).millisecondsSinceEpoch)),
      ),
    }, exam: examJson(student: true, items: _studentItems, allowRevise: true, endsAt: _now + 600000, mySubmission: submissionJson()));
    await openLive(tester, api, [liveExam(allowRevise: true)]);
    expect(find.text('已交卷'), findsOneWidget);
    expect(find.text('10:01:00'), findsOneWidget);
    expect(find.text('第一版'), findsOneWidget);
    expect(find.byKey(const ValueKey('exam-revise')), findsNothing);
    expect(find.byKey(const ValueKey('exam-submit')), findsNothing);
    expect(find.byKey(const ValueKey('exam-text')), findsNothing);
    expect(find.text('交卷後無法再修改答案。'), findsOneWidget);
    expect(api.calls('POST', '/activities/q1/submission'), isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('"Other" without anything written is stopped before handing in', (tester) async {
    final items = [
      examItem('i2', type: 'text', prompt: '說明理由', withKey: false),
      {...examItem('i1', prompt: '1+1=?', withKey: false), 'allow_other': true},
    ];
    final api = await studentApi({
      'POST /activities/q1/submission': (o) async => json(receipt()),
    }, exam: examJson(student: true, items: items, endsAt: _now + 600000));
    await openLive(tester, api, [liveExam()]);
    await tapKey(tester, 'item1-exam-option-other');
    await tapKey(tester, 'exam-submit');
    expect(find.text('第 2 題已選擇「其他」但未填寫內容。請填寫內容或改選其他選項後再交卷。'), findsOneWidget);
    expect(find.byKey(const ValueKey('exam-review')), findsNothing);
    expect(api.calls('POST', '/activities/q1/submission'), isEmpty);

    // Written: handed in as "Other".
    await tester.enterText(find.byKey(const ValueKey('item1-exam-answer-other')), '剛好是二');
    await tester.pump();
    await tapKey(tester, 'exam-submit');
    await tapKey(tester, 'exam-hand-in');
    expect(bodyOf(api.calls('POST', '/activities/q1/submission').single)['answers'], [
      {
        'item_id': 'i1',
        'answer': {'other': '剛好是二'},
      },
    ]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('after settle and reveal: total score, per-item scores, the key and explanations (S-EXAM-02)', (tester) async {
    final api = await studentApi(
      {
        'GET /activities/q1/my-response': (o) async => json({
          ...mine([
            {
              'response_id': 'r1',
              'item_id': 'i1',
              'answer': {
                'options': ['i1a'],
              },
              'rev': 1,
              'submitted_at': _now,
              'is_correct': true,
              'score': 5,
            },
            {
              'response_id': 'r2',
              'item_id': 'i2',
              'answer': {'text': '我的理由'},
              'rev': 1,
              'submitted_at': _now,
              'is_correct': null,
              'score': 2.5,
            },
          ], submission: submissionJson(status: 'graded', submittedAt: _now, auto: 5, manual: 2.5, total: 7.5)),
          'source': 'd1',
          'phase': 'closed',
        }),
      },
      exam: examJson(
        status: 'closed',
        revealed: true,
        student: true,
        items: [
          examItem('i2', type: 'text', prompt: '說明理由', explanation: 'ex2'),
          examItem('i1', prompt: '1+1=?'),
        ],
        mySubmission: submissionJson(status: 'graded', submittedAt: _now, auto: 5, manual: 2.5, total: 7.5),
      ),
    );
    await bootApp(tester, api, location: '/courses/c1/activities/q1', settle: false, size: const Size(600, 1600));
    await connectLive(tester, api);
    expect(find.text('7.5 / 10 分'), findsOneWidget);
    expect(find.text('自動 5 · 人工 2.5'), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const ValueKey('exam-item-score'))).data, '2.5 / 5 分');
    expect(tester.widget<Text>(find.byKey(const ValueKey('item1-exam-item-score'))).data, '5 / 5 分');
    expect(find.byKey(const ValueKey('exam-explanation')), findsOneWidget);
    expect(find.byKey(const ValueKey('item1-exam-explanation')), findsNothing);
    expect(
      find.descendant(of: find.byKey(const ValueKey('item1-exam-option-0')), matching: find.byIcon(AppIcons.circleCheck)),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('exam-submit')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('closed but not revealed: waiting for the teacher', (tester) async {
    final api = await studentApi(
      {
        'GET /activities/q1/my-response': (o) async => json(
          mine(
            const [],
            submission: submissionJson(status: 'submitted', submittedAt: _now),
          ),
        ),
      },
      exam: examJson(
        status: 'closed',
        student: true,
        items: _studentItems,
        mySubmission: submissionJson(status: 'submitted'),
      ),
    );
    await bootApp(tester, api, location: '/courses/c1/activities/q1', settle: false, size: const Size(600, 1600));
    await connectLive(tester, api);
    expect(find.text('已交卷，教師公布後可查看得分與詳解'), findsOneWidget);
    expect(find.byKey(const ValueKey('exam-result')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('revealed result: my own score corrections with the reason (SDD §22.58)', (tester) async {
    final api = await studentApi(
      {
        'GET /activities/q1/my-response': (o) async => json(
          mine(
            const [],
            submission: submissionJson(status: 'graded', submittedAt: _now, auto: 5, manual: 0, total: 5),
          ),
        ),
        'GET /activities/q1/corrections': (o) async => json({
          'results': [
            {
              'id': 'c1',
              'item_id': 'i1',
              'item_no': 1,
              'op': 'full_credit',
              'reason': '題目有誤',
              'created_at': _now,
              'item_before': 0,
              'item_after': 5,
              'total_before': 0,
              'total_after': 5,
            },
          ],
        }),
      },
      exam: examJson(
        status: 'closed',
        revealed: true,
        student: true,
        items: _studentItems,
        mySubmission: submissionJson(status: 'graded', total: 5),
      ),
    );
    await bootApp(tester, api, location: '/courses/c1/activities/q1', settle: false, size: const Size(600, 1600));
    await connectLive(tester, api);
    await tester.pump();
    expect(find.byKey(const ValueKey('my-corrections')), findsOneWidget);
    expect(find.textContaining('0 → 5 分，總分 0 → 5'), findsOneWidget);
    expect(find.text('理由：題目有誤'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('revealed result: how each question was scored, and an appeal sent from it (SDD §22.58.7)', (tester) async {
    final sent = <Map<String, dynamic>>[];
    final api = await studentApi(
      {
        'GET /activities/q1/my-response': (o) async => json(
          mine(
            const [],
            submission: submissionJson(status: 'graded', submittedAt: _now, auto: 5, manual: 0, total: 5),
          ),
        ),
        'GET /activities/q1/corrections': (o) async => json({
          'results': <Object>[],
          'questions': [
            {
              'item_id': 'i1',
              'by': 'person',
              'changes': [
                {'from': 0, 'to': 5, 'reason': '題目有誤'},
              ],
              'can_appeal': sent.isEmpty,
              'appeal': sent.isEmpty ? null : {...sent.single, 'status': 'open', 'answer': null},
            },
          ],
        }),
        'POST /activities/q1/items/i1/appeals': (o) async {
          sent.add(bodyOf(o));
          return json({'id': 'p1', 'status': 'open'});
        },
      },
      exam: examJson(
        status: 'closed',
        revealed: true,
        student: true,
        items: _studentItems,
        mySubmission: submissionJson(status: 'graded', total: 5),
      ),
    );
    await bootApp(tester, api, location: '/courses/c1/activities/q1', settle: false, size: const Size(600, 1600));
    await connectLive(tester, api);
    await tester.pump();
    expect(find.text('人工批改'), findsOneWidget);
    expect(find.text('分數 0 → 5 · 題目有誤'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('my-appeal-2')));
    await tester.tap(find.byKey(const ValueKey('my-appeal-2')));
    await tester.pump(const Duration(seconds: 1));
    await tester.enterText(
      find.descendant(of: find.byKey(const ValueKey('appeal-text')), matching: find.byType(EditableText)),
      '請再看一次第二行的說明內容。',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('appeal-send')));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(sent.single, {'category': 'grading', 'text': '請再看一次第二行的說明內容。'});
    expect(find.text('申訴待回覆'), findsOneWidget);
    expect(find.byKey(const ValueKey('my-appeal-2')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the teacher ends the exam: what is on the paper is handed in at once, newer than any draft', (tester) async {
    final sent = <Map<String, dynamic>>[];
    final api = await studentApi({
      'POST /activities/q1/submission': (o) async {
        sent.add(bodyOf(o));
        return json(receipt());
      },
    });
    await openLive(tester, api, [liveExam()]);
    await tester.enterText(find.byKey(const ValueKey('exam-text')), '最後一句');
    await tester.pump(const Duration(seconds: 1));
    api.live.last.push('activity.closed', seq: 2, data: {'activity_id': 'q1', 'run_no': 1, 'closed_at': _now, 'reason': 'manual'});
    await tester.pump(const Duration(milliseconds: 200));
    expect(sent.single['answers'], [
      {
        'item_id': 'i2',
        'answer': {'text': '最後一句'},
      },
    ]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('it did not arrive in time: the paper shown is the one the server has', (tester) async {
    var closed = false;
    final api = await studentApi({
      'POST /activities/q1/submission': (o) async => FakeResponse.error(409, 'live.errClosed'),
      'GET /activities/q1': (o) async => json(
        examJson(
          student: true,
          items: _studentItems,
          endsAt: _now + 600000,
          status: closed ? 'closed' : 'open',
          mySubmission: submissionJson(status: closed ? 'submitted' : 'in_progress'),
        ),
      ),
      'GET /activities/q1/my-response': (o) async => json(
        mine([
          if (closed)
            {
              'item_id': 'i2',
              'response_id': 'r2',
              'answer': {'text': '舊的草稿'},
              'rev': 1,
              'submitted_at': _now,
            },
        ], submission: submissionJson(status: closed ? 'submitted' : 'in_progress')),
      ),
    });
    await openLive(tester, api, [liveExam()]);
    await tester.enterText(find.byKey(const ValueKey('exam-text')), '沒送到的最後一句');
    await tester.pump(const Duration(seconds: 1));
    closed = true;
    api.live.last
      ..push('activity.closed', seq: 2, data: {'activity_id': 'q1', 'run_no': 1, 'closed_at': _now, 'reason': 'manual'})
      ..push('activity.settled', seq: 3, data: {'activity_id': 'q1'});
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text('舊的草稿'), findsOneWidget);
    expect(find.text('沒送到的最後一句'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the teacher ends the exam: a page nothing was written on sends nothing (another device may have the paper)', (tester) async {
    final api = await studentApi({'POST /activities/q1/submission': (o) async => json(receipt())});
    await openLive(tester, api, [liveExam()]);
    api.live.last.push('activity.closed', seq: 2, data: {'activity_id': 'q1', 'run_no': 1, 'closed_at': _now, 'reason': 'manual'});
    await tester.pump(const Duration(seconds: 2));
    expect(api.calls('POST', '/activities/q1/submission'), isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a grades hint re-reads a closed paper (and my corrections); one for another exam, or while writing, reads nothing', (
    tester,
  ) async {
    final closed = examJson(
      status: 'closed',
      revealed: true,
      student: true,
      items: _studentItems,
      mySubmission: submissionJson(status: 'graded', total: 5),
    );
    final api = await studentApi({
      'GET /activities/q1/corrections': (o) async => json({'results': <Object>[]}),
    }, exam: closed);
    await bootApp(tester, api, location: '/courses/c1/activities/q1', settle: false, size: const Size(600, 1600));
    await connectLive(tester, api);
    await tester.pump();
    final reads = api.calls('GET', '/activities/q1').length;
    final corrections = api.calls('GET', '/activities/q1/corrections').length;
    api.live.last.push('course.changed', data: {'course_id': 'c1', 'scope': 'grades', 'id': 'other'});
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/activities/q1'), hasLength(reads));
    api.live.last.push('course.changed', data: {'course_id': 'c1', 'scope': 'grades', 'id': 'q1'});
    await tester.pumpAndSettle();
    // One hint: the paper is read again and so is my corrections list (each at most twice: the page's reload also rebuilds the card).
    expect(api.calls('GET', '/activities/q1').length, inInclusiveRange(reads + 1, reads + 2));
    expect(api.calls('GET', '/activities/q1/corrections').length, inInclusiveRange(corrections + 1, corrections + 2));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a grades hint without an id (the scheme was saved) never reads a paper that is still being written', (tester) async {
    final api = await studentApi(const {});
    await openLive(tester, api, [liveExam()]);
    final reads = api.calls('GET', '/activities/q1').length;
    api.live.last.push('course.changed', data: {'course_id': 'c1', 'scope': 'grades'});
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/activities/q1'), hasLength(reads));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('submitted-exam receipt labels paper total as full marks rather than total score', (tester) async {
    final submitted = examJson(
      status: 'open',
      student: true,
      items: _studentItems,
      endsAt: _now + 600000,
      mySubmission: submissionJson(status: 'submitted', submittedAt: _now),
    );
    final api = await studentApi({
      'GET /activities/q1/my-response': (o) async => json(
        mine(
          const [],
          submission: submissionJson(status: 'submitted', submittedAt: _now),
        ),
      ),
    }, exam: submitted);
    await openLive(tester, api, [liveExam()]);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('exam-submitted')), findsOneWidget);
    expect(find.text('滿分'), findsOneWidget);
    expect(find.text('10 分'), findsOneWidget);
    expect(find.text('總分'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
