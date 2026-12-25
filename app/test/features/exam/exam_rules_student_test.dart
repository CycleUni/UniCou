// What a student meets of docs/superpowers/specs/2026-12-25-exam-rules-design.md: the time that counts from their own
// start, a hand-in that is final, what `exam.review` leaves of the paper, and the score told at once.
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unicou_app/core/realtime/live_controller.dart';
import 'package:unicou_app/core/realtime/live_state.dart';
import 'package:unicou_app/core/theme/app_icons.dart';
import 'package:unicou_app/features/activities/activity_models.dart';
import 'package:unicou_app/features/exam/early_score.dart';
import 'package:unicou_app/features/exam/exam_rules.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';
import 'exam_answer_test.dart' show mine, receipt, studentApi, tapKey;
import 'exam_entry_test.dart' show entryJson;
import 'exam_fixtures.dart';
import 'exam_room_test.dart' show draftPause, keyed, leaveRoom, openRoom;

int get _now => DateTime.now().millisecondsSinceEpoch;
const _entry = 'GET /activities/q1/exam-entry';
const _paper = 'GET /activities/q1';
const _mine = 'GET /activities/q1/my-response';
const _submit = 'POST /activities/q1/submission';

final _items = [examItem('i4', type: 'text', prompt: '題目甲', withKey: false), examItem('i1', prompt: '題目乙', withKey: false)];

Map<String, Object?> _handedInJson({double? total}) => submissionJson(
  status: total == null ? 'submitted' : 'graded',
  submittedAt: _now - 1000,
  auto: total,
  manual: total == null ? null : 0,
  total: total,
);

/// `GET /activities/q1` as the server answers it: a window and its deadline, and [review] inside `exam`.
Map<String, dynamic> _exam({
  int? myEndsAt,
  bool personal = true,
  String review = 'full',
  String status = 'open',
  String window = 'class',
  bool revealed = false,
  Map<String, Object?>? submission,
  List<Map<String, dynamic>>? items,
  int? durationSec = 600,
}) => {
  ...examJson(
    student: true,
    status: status,
    revealed: revealed,
    items: items ?? _items,
    mySubmission: submission ?? submissionJson(),
    exam: {'multi_scoring': 'all_or_nothing', 'review': review, 'timing': personal ? 'personal' : 'class'},
  ),
  'ends_at': personal ? null : myEndsAt,
  'duration_sec': durationSec,
  'my_window': {'state': window, 'ends_at': myEndsAt, 'starts_at': null, 'extra_sec': 0},
  'my_ends_at': myEndsAt,
  if (window == 'ended') ...{'ended_reason': 'time_up', 'results_pending': true},
};

/// The student's own copy in the live snapshot: it does not say how the time counts.
Map<String, dynamic> _live({int? myEndsAt, String review = 'full', String phase = 'open', List<Map<String, dynamic>>? items}) => {
  ...liveActivity(kind: 'exam', phase: phase, items: items ?? _items),
  'ends_at': null,
  'my_window': {'state': phase == 'open' ? 'class' : 'ended', 'ends_at': myEndsAt},
  'my_ends_at': myEndsAt,
  'review': review,
  if (phase == 'closed') ...{'ended_reason': 'time_up', 'results_pending': true},
};

void _push(FakeApi api, int seq, Map<String, Object?> data) =>
    api.live.last.push('activity.updated', seq: seq, data: {'activity_id': 'q1', 'run_no': 1, ...data});

/// `activity.updated` for one student, as after their start or added time.
Map<String, Object?> _own(int? endsAt, {String state = 'class', int? durationSec = 600, int? latest}) => {
  'phase': 'open',
  'my_window': {'state': state, 'ends_at': endsAt},
  'my_ends_at': endsAt,
  'timing': 'personal',
  'duration_sec': durationSec,
  'latest_end_at': latest,
};

/// Lets answers come in, fake and real time both.
Future<void> _some(WidgetTester tester, [int ms = 300]) async {
  await tester.runAsync(() => Future<void>.delayed(Duration(milliseconds: ms)));
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(seconds: 1));
  }
}

String _clock(WidgetTester tester) => tester.widget<Text>(keyed('countdown')).data!;

LiveState _state(WidgetTester tester) => ProviderScope.containerOf(tester.element(find.byType(Scaffold).first)).read(liveProvider('c1'));

Future<String> _stored() async {
  final p = await SharedPreferences.getInstance();
  return jsonEncode({for (final k in p.getKeys()) k: '${p.get(k)}'});
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('which deadline counts', () {
    Activity paper({int? end, bool personal = true}) => Activity.fromJson(_exam(myEndsAt: end, personal: personal));
    LiveActivity live(Map<String, dynamic> j) => LiveActivity.fromJson(j);

    test('a null from before the start does not win over the paper; any time it does say does', () {
      expect(examDeadline(paper(end: 5000), live(_live())), 5000);
      expect(examDeadline(paper(end: 5000), live(_live(myEndsAt: 9000))), 9000);
      expect(examDeadline(paper(end: 5000), null), 5000);
    });

    test('personal without a length or a class end: no limit', () {
      final none = live({..._live(), 'timing': 'personal', 'duration_sec': null, 'latest_end_at': null});
      expect(examDeadline(paper(end: 5000), none), isNull);
      expect(examDeadline(paper(), live(_live())), isNull);
    });

    test('the class\'s time as ever: a null deadline takes the end away', () {
      expect(examDeadline(paper(end: 5000, personal: false), live(_live())), isNull);
    });

    test('another run says nothing about this one\'s live null', () {
      expect(examDeadline(paper(end: 5000), live({..._live(), 'run_no': 2})), isNull);
    });
  });

  test('allow_revise of an exam is read as false, of another kind as sent', () {
    expect(LiveActivity.fromJson(liveActivity(kind: 'exam', allowRevise: true)).allowRevise, isFalse);
    expect(LiveActivity.fromJson(liveActivity(allowRevise: true)).allowRevise, isTrue);
  });

  test('early_score: absent or malformed is none', () {
    expect(EarlyScore.fromJson(null), isNull);
    expect(EarlyScore.fromJson({'score': 3}), isNull);
    expect(EarlyScore.fromJson({'score': 3, 'max': 10})!.pendingItems, 0);
  });

  group('the page before a personal exam', () {
    Future<FakeApi> entry(WidgetTester tester, Map<String, Object?> more, {Size size = const Size(600, 1600)}) async {
      final api = await studentApi({
        _entry: (o) async => json({...entryJson(endsAt: null), 'timing': 'personal', ...more}),
      }, exam: _exam(myEndsAt: _now + 600000));
      await openRoom(tester, api, live: _live(), size: size);
      expect(keyed('exam-entry'), findsOneWidget);
      return api;
    }

    for (final width in [360.0, 1280.0]) {
      testWidgets('its length, that it starts with me, and the latest end; no countdown ($width wide)', (tester) async {
        await entry(tester, {'duration_sec': 5400, 'latest_end_at': _now + 7200000}, size: Size(width, 1600));
        expect(find.text('90 分鐘'), findsOneWidget);
        expect(find.textContaining('開始作答後才會計時'), findsOneWidget);
        expect(find.text('最晚結束時間'), findsOneWidget);
        expect(keyed('exam-entry-latest'), findsOneWidget);
        expect(keyed('exam-entry-short'), findsNothing);
        expect(keyed('countdown'), findsNothing);
        expect(tester.takeException(), isNull);
        await leaveRoom(tester);
      });
    }

    testWidgets('less than the whole length left: says how much', (tester) async {
      await entry(tester, {'duration_sec': 5400, 'latest_end_at': _now + 20 * 60000 + 30000});
      expect(find.textContaining('剩約 20 分鐘'), findsOneWidget);
      expect(keyed('exam-entry-start'), findsOneWidget);
      await leaveRoom(tester);
    });

    testWidgets('neither a length nor an end', (tester) async {
      await entry(tester, {'duration_sec': null, 'latest_end_at': null});
      expect(find.text('不限時'), findsOneWidget);
      expect(keyed('exam-entry-own-clock'), findsNothing);
      await leaveRoom(tester);
    });

    testWidgets('time added while I wait here: the new length', (tester) async {
      var length = 5400;
      final api = await studentApi({
        _entry: (o) async => json({...entryJson(endsAt: null), 'timing': 'personal', 'duration_sec': length}),
      });
      await openRoom(tester, api, live: _live());
      length = 6000;
      _push(api, 5, _own(null, durationSec: 6000));
      await _some(tester);
      expect(find.text('100 分鐘'), findsOneWidget);
      await leaveRoom(tester);
    });

    testWidgets('a server that does not say how the time counts: as before', (tester) async {
      final api = await studentApi({_entry: (o) async => json(entryJson())});
      await openRoom(tester, api, live: _live(myEndsAt: _now + 600000));
      expect(keyed('exam-entry-length'), findsNothing);
      expect(keyed('exam-entry-own-clock'), findsNothing);
      await leaveRoom(tester);
    });
  });

  group('my own time', () {
    testWidgets('the live null from before my start hides neither the countdown nor the hand-in at the end', (tester) async {
      final end = _now + 3000;
      final api = await studentApi({_submit: (o) async => json(receipt())}, exam: _exam(myEndsAt: end));
      await openRoom(tester, api, live: _live(), settle: false);
      await tester.pump(const Duration(milliseconds: 200));
      expect(keyed('countdown'), findsOneWidget);
      await tester.enterText(keyed('exam-text'), '我的答案');
      await _some(tester, 3500);
      expect(api.calls('POST', '/activities/q1/submission'), hasLength(1));
      expect(keyed('submitted-receipt'), findsOneWidget);
      await leaveRoom(tester);
    });

    testWidgets('time added while I write lengthens the running countdown, and the old end hands nothing in', (tester) async {
      final api = await studentApi({_submit: (o) async => json(receipt())}, exam: _exam(myEndsAt: _now + 3000));
      await openRoom(tester, api, live: _live(), settle: false);
      await tester.pump(const Duration(milliseconds: 200));
      await tester.enterText(keyed('exam-text'), '寫到一半');
      final before = _clock(tester);
      _push(api, 5, _own(_now + 1200000, durationSec: 1800));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await _some(tester, 3500);
      expect(_clock(tester), isNot(before));
      expect(_clock(tester), contains('19:'));
      expect(api.calls('POST', '/activities/q1/submission'), isEmpty);
      expect(keyed('exam-text'), findsOneWidget);
      await leaveRoom(tester);
    });

    testWidgets('a reload shows the same deadline, whatever the live copy knows', (tester) async {
      final end = _now + 20 * 60000 + 30000;
      final api = await studentApi(const {}, exam: _exam(myEndsAt: end));
      for (final live in [_live(), _live(myEndsAt: end)]) {
        await openRoom(tester, api, live: live, settle: false);
        await tester.pump(const Duration(milliseconds: 200));
        expect(_clock(tester), contains('20:'));
        await leaveRoom(tester);
      }
    });

    testWidgets('no limit: no countdown, and it can be written', (tester) async {
      final api = await studentApi(const {}, exam: _exam(durationSec: null));
      await openRoom(tester, api, live: _live());
      expect(keyed('countdown'), findsNothing);
      expect(keyed('exam-text'), findsOneWidget);
      await leaveRoom(tester);
    });

    testWidgets('over while the class goes on: handed in, never an editable paper, and more time opens it again', (tester) async {
      var end = _now + 600000;
      final api = await studentApi({
        _paper: (o) async => json(_exam(myEndsAt: end)),
        _submit: (o) async => FakeResponse.error(409, 'live.errTimeUp'),
      });
      await openRoom(tester, api, live: _live(myEndsAt: end));
      _push(api, 5, {
        'phase': 'closed',
        'ended_reason': 'time_up',
        'results_pending': true,
        'my_window': {'state': 'ended', 'ends_at': _now},
        'my_ends_at': _now,
      });
      await _some(tester);
      expect(keyed('exam-text'), findsNothing);
      expect(keyed('exam-submit'), findsNothing);
      expect(find.text('作答時間已結束'), findsWidgets);

      end = _now + 900000;
      _push(api, 6, _own(end, state: 'extended'));
      await _some(tester);
      expect(keyed('exam-text'), findsOneWidget);
      expect(keyed('countdown'), findsOneWidget);
      await leaveRoom(tester);
    });

    testWidgets('opened on another device after my time: closed there too', (tester) async {
      final api = await studentApi(
        const {},
        exam: _exam(myEndsAt: _now - 5000, status: 'closed', window: 'ended'),
      );
      await openRoom(
        tester,
        api,
        live: _live(myEndsAt: _now - 5000, phase: 'closed'),
      );
      expect(keyed('exam-text'), findsNothing);
      expect(find.text('作答時間已結束'), findsWidgets);
      await leaveRoom(tester);
    });
  });

  group('after the hand-in, review: score', () {
    /// A server that keeps the questions from the moment the paper is in.
    ({Map<String, Handler> routes, List<Map<String, dynamic>> posts}) server({Map<String, Object?>? early}) {
      final posts = <Map<String, dynamic>>[];
      return (
        posts: posts,
        routes: {
          _paper: (o) async => json(
            posts.isEmpty
                ? _exam(review: 'score', myEndsAt: _now + 600000)
                : _exam(review: 'score', myEndsAt: _now + 600000, items: const [], submission: _handedInJson()),
          ),
          _mine: (o) async =>
              json({...mine(const [], submission: posts.isEmpty ? null : _handedInJson()), 'review': 'score', 'early_score': ?early}),
          _submit: (o) async {
            posts.add(bodyOf(o));
            return json({...receipt(), 'early_score': ?early});
          },
        },
      );
    }

    testWidgets('no question or answer stays on the screen, in the live copy or on this device', (tester) async {
      final s = server();
      final api = await studentApi(s.routes);
      await openRoom(
        tester,
        api,
        live: _live(review: 'score', myEndsAt: _now + 600000),
      );
      expect(find.text('題目甲'), findsOneWidget);
      await tester.enterText(keyed('exam-text'), '祕密答案');
      await draftPause(tester);
      expect(await _stored(), contains('祕密答案'));
      await tapKey(tester, 'exam-submit');
      await tapKey(tester, 'exam-hand-in');
      await _some(tester);
      expect(s.posts.single['answers'], hasLength(1));

      for (final t in ['題目甲', '題目乙', '祕密答案']) {
        expect(find.textContaining(t, skipOffstage: false), findsNothing, reason: t);
      }
      expect(keyed('submitted-receipt'), findsOneWidget);
      expect(find.text('這份考試在作答結束後不顯示題目與作答內容。'), findsOneWidget);
      expect(find.text('教師公布後可查看總分。'), findsOneWidget);
      expect(find.textContaining('已作答'), findsNothing);
      expect(keyed('exam-early-score'), findsNothing);
      expect(_state(tester).activities['q1']!.items, isEmpty);
      final kept = await _stored();
      expect(kept, isNot(contains('祕密答案')));
      expect(kept, isNot(contains('題目甲')));
      await leaveRoom(tester);

      // And after a reload: a receipt, not an error or an empty paper.
      await openRoom(
        tester,
        api,
        live: _live(review: 'score', items: const []),
      );
      expect(keyed('submitted-receipt'), findsOneWidget);
      expect(find.text('這份考試在作答結束後不顯示題目與作答內容。'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await leaveRoom(tester);
    });

    testWidgets('handed in by itself at my own end: the answers go in first, then nothing is left', (tester) async {
      final s = server();
      final api = await studentApi(s.routes);
      await openRoom(
        tester,
        api,
        live: _live(review: 'score', myEndsAt: _now + 600000),
      );
      await tester.enterText(keyed('exam-text'), '最後的答案');
      _push(api, 5, {
        'phase': 'closed',
        'ended_reason': 'time_up',
        'my_window': {'state': 'ended', 'ends_at': _now},
        'my_ends_at': _now,
      });
      await _some(tester);
      expect(jsonEncode(s.posts.single['answers']), contains('最後的答案'));
      expect(find.textContaining('最後的答案', skipOffstage: false), findsNothing);
      expect(find.text('題目甲', skipOffstage: false), findsNothing);
      expect(await _stored(), isNot(contains('最後的答案')));
      await leaveRoom(tester);
    });

    testWidgets('a hand-in that could not go out keeps its answers until it does', (tester) async {
      final s = server();
      var down = true;
      final api = await studentApi({
        ...s.routes,
        _submit: (o) async => down ? FakeResponse.error(503, 'common.errUnavailable') : await s.routes[_submit]!(o),
      });
      await openRoom(
        tester,
        api,
        live: _live(review: 'score', myEndsAt: _now + 600000),
      );
      await tester.enterText(keyed('exam-text'), '等待中');
      await tapKey(tester, 'exam-submit');
      await tester.tap(keyed('exam-hand-in'));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(seconds: 3));
      }
      expect(keyed('outbox-waiting'), findsOneWidget);
      expect(await _stored(), contains('等待中'));
      down = false;
      await tester.tap(keyed('outbox-retry').first);
      await _some(tester);
      expect(jsonEncode(s.posts.single['answers']), contains('等待中'));
      expect(keyed('submitted-receipt'), findsOneWidget);
      expect(await _stored(), isNot(contains('等待中')));
      await leaveRoom(tester);
    });

    testWidgets('published: the total alone', (tester) async {
      final done = _handedInJson(total: 7);
      final api = await studentApi({
        _mine: (o) async => json({...mine(const [], submission: done), 'review': 'score'}),
      }, exam: _exam(review: 'score', status: 'closed', revealed: true, items: const [], submission: done));
      await openRoom(tester, api, live: liveActivity(id: 'other'));
      expect(find.textContaining('7'), findsWidgets);
      expect(find.textContaining('自動'), findsNothing);
      expect(find.text('這份考試在作答結束後不顯示題目與作答內容。'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await leaveRoom(tester);
    });

    for (final width in [360.0, 1280.0]) {
      testWidgets('the score so far, and how many answers still wait ($width wide)', (tester) async {
        final s = server(early: {'score': 5, 'max': 10, 'pending_items': 1});
        final api = await studentApi(s.routes);
        await openRoom(
          tester,
          api,
          live: _live(review: 'score', myEndsAt: _now + 600000),
          size: Size(width, 1600),
        );
        await tapKey(tester, 'exam-submit');
        await tapKey(tester, 'exam-hand-in');
        await _some(tester);
        expect(tester.widget<Text>(keyed('exam-early-score')).data, '5 / 10 分');
        expect(find.text('還有 1 題等待教師批改，得分可能會改變。'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await leaveRoom(tester);
      });
    }
  });

  group('after the hand-in, review: paper', () {
    final answered = [
      {
        'response_id': 'r1',
        'item_id': 'i1',
        'answer': {
          'options': ['i1a'],
        },
        'rev': 1,
        'submitted_at': _now,
        'score': 5,
      },
    ];

    testWidgets('questions and my answers, no result yet; the score so far with nothing pending', (tester) async {
      final api = await studentApi({
        _mine: (o) async => json({
          ...mine(answered, submission: _handedInJson()),
          'review': 'paper',
          'early_score': {'score': 5, 'max': 10, 'pending_items': 0},
        }),
      }, exam: _exam(review: 'paper', myEndsAt: _now + 600000, submission: _handedInJson()));
      await openRoom(
        tester,
        api,
        live: _live(review: 'paper', myEndsAt: _now + 600000),
      );
      expect(find.text('題目甲'), findsOneWidget);
      expect(find.text('教師公布後可查看得分。'), findsOneWidget);
      expect(tester.widget<Text>(keyed('exam-early-score')).data, '5 / 10 分');
      expect(keyed('exam-early-pending'), findsNothing);
      expect(keyed('exam-revise'), findsNothing);
      await leaveRoom(tester);
    });

    testWidgets('a score that is not final yet is read again by itself', (tester) async {
      var isFinal = false;
      final api = await studentApi({
        _mine: (o) async => json({
          ...mine(answered, submission: _handedInJson()),
          'review': 'paper',
          if (!isFinal) 'early_score_wait_ms': 90000 else 'early_score': {'score': 5, 'max': 10, 'pending_items': 0},
        }),
      }, exam: _exam(review: 'paper', myEndsAt: _now + 600000, submission: _handedInJson()));
      await openRoom(
        tester,
        api,
        live: _live(review: 'paper', myEndsAt: _now + 600000),
      );
      expect(keyed('exam-early-score'), findsNothing);
      isFinal = true;
      await tester.pump(const Duration(seconds: 90));
      await _some(tester);
      expect(tester.widget<Text>(keyed('exam-early-score')).data, '5 / 10 分');
      await leaveRoom(tester);
    });

    testWidgets('published: total and each score, no key even if an item carried one; the early score is gone', (tester) async {
      final done = _handedInJson(total: 5);
      final keyedItems = [examItem('i4', type: 'text', prompt: '題目甲'), examItem('i1', prompt: '題目乙', explanation: 'f1')];
      Future<void> open(String review) async {
        final api = await studentApi({
          _mine: (o) async => json({
            ...mine(answered, submission: done),
            'review': review,
            'early_score': {'score': 1, 'max': 10, 'pending_items': 1},
          }),
        }, exam: _exam(review: review, status: 'closed', revealed: true, items: keyedItems, submission: done));
        await openRoom(tester, api, live: liveActivity(id: 'other'));
      }

      await open('paper');
      expect(find.text('題目乙'), findsOneWidget);
      expect(find.textContaining('5 / 5 分'), findsWidgets);
      expect(find.text('詳解'), findsNothing);
      expect(find.descendant(of: keyed('item1-exam-option-0'), matching: find.byIcon(AppIcons.circleCheck)), findsNothing);
      expect(keyed('exam-early-score'), findsNothing);
      await leaveRoom(tester);

      await open('full');
      expect(find.text('詳解'), findsOneWidget);
      expect(find.descendant(of: keyed('item1-exam-option-0'), matching: find.byIcon(AppIcons.circleCheck)), findsOneWidget);
      await leaveRoom(tester);
    });
  });
}
