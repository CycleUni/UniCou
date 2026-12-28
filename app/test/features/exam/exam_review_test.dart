// The review before handing in and the receipt after it (docs/superpowers/specs/2026-12-24-exam-room-design.md).
import 'dart:async';
import 'dart:ui' show Tristate;

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unicou_app/core/theme/app_theme.dart';
import 'package:unicou_app/features/activities/image_upload_field.dart';
import 'package:unicou_app/features/exam/exam_answer_view.dart' show examSubmitRetryDelays;
import 'package:unicou_app/features/exam/exam_review.dart';
import 'package:unicou_app/l10n/gen/app_localizations.dart';
import 'package:unicou_app/shared/ui/ui.dart';
import 'package:unicou_app/shared/widgets/countdown.dart';

import '../../helpers/fake_api.dart';
import 'exam_answer_test.dart' show mine, receipt, studentApi, tapKey;
import 'exam_entry_test.dart' show entryJson;
import 'exam_fixtures.dart';
import 'exam_room_test.dart' show draftPause, keyed, leaveRoom, openRoom, roomExam, roomItems, roomLive, teacherEnds;

const _submit = '/activities/q1/submission';

int get _now => DateTime.now().millisecondsSinceEpoch;

int _sent(FakeApi api) => api.calls('POST', _submit).length;

/// From page 1 to the review, over the last page.
Future<void> _toReview(WidgetTester tester) async {
  while (keyed('exam-page-next').evaluate().isNotEmpty) {
    await tapKey(tester, 'exam-page-next');
  }
  await tapKey(tester, 'exam-submit');
}

/// Until the clock (the real one) is past [endsAt] and the countdown has seen it.
Future<void> _runOut(WidgetTester tester, int endsAt) async {
  await tester.runAsync(() => Future<void>.delayed(Duration(milliseconds: (endsAt - _now).clamp(0, 60000) + 100)));
  await tester.pump(const Duration(seconds: 1));
}

/// A press where the hand-in button is now, whatever is there by then. It draws no frame.
Future<void> Function() _press(WidgetTester tester) {
  final at = tester.getCenter(keyed('exam-hand-in'));
  return () => tester.tapAt(at);
}

Map<String, Object?> _handedIn(int at, {String text = '第一版'}) => mine([
  {
    'item_id': 'i4',
    'answer': {'text': text},
    'rev': 1,
    'submitted_at': at,
  },
], submission: submissionJson(status: 'submitted', submittedAt: at));

Future<void> _offline(WidgetTester tester, FakeApi api) async {
  api.connectivity.add([ConnectivityResult.none]);
  await tester.pumpAndSettle();
}

Future<void> _online(WidgetTester tester, FakeApi api) async {
  api.connectivity.add([ConnectivityResult.wifi]);
  await tester.pumpAndSettle();
}

/// Lets the immediate retries run out.
Future<void> _exhaust(WidgetTester tester) async {
  for (final d in examSubmitRetryDelays) {
    await tester.pump(d);
    await tester.pump();
  }
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('the review', () {
    testWidgets('lists what is unanswered and marked by number, sends nothing yet, and every question stays', (tester) async {
      final api = await studentApi({'POST $_submit': (o) async => json(receipt())}, exam: roomExam());
      await openRoom(tester, api);
      await tester.enterText(keyed('exam-text'), '答');
      await tapKey(tester, 'exam-mark');
      await tapKey(tester, 'item1-exam-mark');
      await tapKey(tester, 'exam-page-next');
      await tapKey(tester, 'exam-page-next');
      final picture = tester.state(find.byType(ImageUploadField));
      expect(find.text('檢查並交卷'), findsOneWidget);
      await tapKey(tester, 'exam-submit');

      expect(keyed('exam-review'), findsOneWidget);
      expect(find.text('已作答 1 / 5 題'), findsOneWidget);
      expect(find.text('尚有 4 題未作答'), findsOneWidget);
      expect(find.text('已標記 2 題'), findsOneWidget);
      for (final (i, missing, marked) in [(0, false, true), (1, true, true), (2, true, false), (3, true, false), (4, true, false)]) {
        expect(keyed('exam-review-missing-$i'), missing ? findsOneWidget : findsNothing, reason: '$i');
        expect(keyed('exam-review-marked-$i'), marked ? findsOneWidget : findsNothing, reason: '$i');
      }
      expect(keyed('exam-review-clear'), findsNothing);
      expect(find.text('交卷後無法再修改答案。'), findsOneWidget);
      expect(_sent(api), 0);
      // Still in the room: the time, the list and every question.
      expect(find.byType(Countdown), findsOneWidget);
      expect(keyed('exam-list-open'), findsOneWidget);
      expect(find.text('題 C'), findsNothing);
      expect(tester.state(find.byType(ImageUploadField, skipOffstage: false)), same(picture));

      await tapKey(tester, 'exam-review-missing-2');
      expect(keyed('exam-review'), findsNothing);
      expect(find.text('第 2 頁，共 3 頁'), findsOneWidget);
      expect(find.text('題 E'), findsOneWidget);

      await _toReview(tester);
      await tapKey(tester, 'exam-list-open');
      await tapKey(tester, 'exam-list-item-0');
      expect(keyed('exam-review'), findsNothing);
      expect(find.text('題 D'), findsOneWidget);
      expect(find.text('答'), findsOneWidget);
      expect(_sent(api), 0);
      await leaveRoom(tester);
    });

    testWidgets('everything answered and nothing marked: it says so', (tester) async {
      final api = await studentApi(const {}, exam: {...roomExam(), 'items': roomItems.take(2).toList()});
      await openRoom(tester, api);
      await tester.enterText(keyed('exam-text'), '答');
      await tapKey(tester, 'item1-exam-option-0');
      await tapKey(tester, 'exam-submit');
      expect(keyed('exam-review-clear'), findsOneWidget);
      expect(find.textContaining('未作答'), findsNothing);
      await leaveRoom(tester);
    });

    testWidgets('it takes the focus, and going back returns to the page and the place that was left', (tester) async {
      final semantics = tester.ensureSemantics();
      final many = [for (var i = 0; i < 40; i++) examItem('m$i', type: 'text', prompt: '題號$i', withKey: false)];
      final api = await studentApi(const {}, exam: {...roomExam(pageSize: 20), 'items': many});
      await openRoom(tester, api, size: const Size(390, 844));
      await tapKey(tester, 'exam-page-next');
      await tester.drag(find.text('題號20'), const Offset(0, -900));
      await tester.pumpAndSettle();
      final scroll = find.descendant(of: keyed('exam-room-paper'), matching: find.byType(Scrollable)).first;
      double at() => tester.state<ScrollableState>(scroll).position.pixels;
      final left = at();
      expect(left, greaterThan(400));
      await tester.tap(keyed('exam-submit'));
      await tester.pumpAndSettle();
      expect(at(), 0);
      expect(tester.getSemantics(find.text('檢查作答')).flagsCollection.isFocused, Tristate.isTrue);
      await tapKey(tester, 'exam-review-back');
      expect(find.text('第 2 頁，共 2 頁', skipOffstage: false), findsOneWidget);
      expect(at(), left);
      // The system's back leads out of the review too, not out of the exam.
      await tester.tap(keyed('exam-submit'));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(keyed('exam-review'), findsNothing);
      expect(keyed('exam-page'), findsOneWidget);
      expect(at(), left);
      await leaveRoom(tester);
      semantics.dispose();
    });

    testWidgets('is not kept over a reload: back on the last page', (tester) async {
      final api = await studentApi(const {}, exam: roomExam());
      await openRoom(tester, api);
      await _toReview(tester);
      await draftPause(tester);
      await leaveRoom(tester);
      await openRoom(tester, api);
      expect(keyed('exam-review'), findsNothing);
      expect(find.text('第 3 頁，共 3 頁'), findsOneWidget);
      await leaveRoom(tester);
    });

    testWidgets('all on one page: the review is there too', (tester) async {
      final api = await studentApi(const {}, exam: roomExam(pageSize: null));
      await openRoom(tester, api);
      await tapKey(tester, 'exam-submit');
      expect(keyed('exam-review'), findsOneWidget);
      expect(find.text('題 A'), findsNothing);
      expect(find.textContaining('無法再修改'), findsOneWidget);
      await tapKey(tester, 'exam-review-back');
      expect(find.text('題 A'), findsOneWidget);
      await leaveRoom(tester);
    });

    testWidgets('a new run and a hand-in on another device close it', (tester) async {
      var run = 1;
      var elsewhere = false;
      final api = await studentApi({
        'GET /activities/q1': (o) async => json(roomExam(runNo: run)),
        'GET /activities/q1/my-response': (o) async =>
            json(elsewhere ? {..._handedIn(_now, text: '別的裝置寫的'), 'run_no': run} : {...mine(const []), 'run_no': run}),
        'POST $_submit': (o) async => json(receipt()),
      });
      await openRoom(tester, api);
      await _toReview(tester);
      run = 2;
      api.live.last.push(
        'snapshot',
        seq: 5,
        ts: _now,
        data: {
          'server_now': 0,
          'attendance': <Object>[],
          'activities': [roomLive(runNo: 2)],
        },
      );
      await tester.pumpAndSettle();
      expect(keyed('exam-review'), findsNothing);
      expect(find.text('第 1 頁，共 3 頁'), findsOneWidget);

      await tester.enterText(keyed('exam-text'), '這台寫的');
      await _toReview(tester);
      elsewhere = true;
      api.live.last.push('submission.accepted', seq: 6, data: {'activity_id': 'q1', 'run_no': 2, 'rev': 1});
      await tester.pumpAndSettle();
      expect(keyed('exam-review'), findsNothing);
      expect(keyed('exam-submitted'), findsOneWidget);
      // What was handed in, not what this device had.
      expect(find.text('別的裝置寫的'), findsOneWidget);
      expect(find.text('這台寫的'), findsNothing);
      expect(_sent(api), 0);
      await leaveRoom(tester);
    });

    testWidgets('a refused hand-in: the message is in view on the review, or the question at fault', (tester) async {
      var fields = <String, String>{};
      final api = await studentApi({
        'POST $_submit': (o) async => fields.isEmpty
            ? FakeResponse.error(403, 'common.errForbidden')
            : FakeResponse.error(400, 'common.errValidation', extra: {'fields': fields}),
      }, exam: roomExam());
      await openRoom(tester, api, size: const Size(390, 700));
      await tester.enterText(keyed('exam-text'), '答');
      await _toReview(tester);
      await tapKey(tester, 'exam-hand-in');
      expect(keyed('exam-review'), findsOneWidget);
      expect(keyed('exam-submitted'), findsNothing);
      final banner = tester.getRect(keyed('error-banner'));
      final paper = tester.getRect(keyed('exam-room-paper'));
      expect(paper.top <= banner.top && banner.top < paper.bottom, isTrue, reason: '$banner in $paper');

      fields = {'answers.0.answer.text': 'activities.validation.textHasNoOptions'};
      await tapKey(tester, 'exam-hand-in');
      expect(_sent(api), 2);
      expect(keyed('exam-review'), findsNothing);
      expect(find.text('題 D'), findsOneWidget);
      await leaveRoom(tester);
    });

    testWidgets('pressed: the button says it is being sent, never "send again", until the server answers', (tester) async {
      final answer = Completer<FakeResponse>();
      final api = await studentApi({'POST $_submit': (o) => answer.future}, exam: roomExam());
      await openRoom(tester, api);
      await _toReview(tester);
      await tester.ensureVisible(keyed('exam-hand-in'));
      await tester.tap(keyed('exam-hand-in'));
      await pumpFrames(tester);
      Finder label(String text) => find.descendant(of: keyed('exam-hand-in'), matching: find.text(text));
      expect(label('送出中…'), findsOneWidget);
      expect(label('立即重送'), findsNothing);
      answer.complete(json(receipt()));
      await tester.pumpAndSettle();
      expect(keyed('exam-submitted'), findsOneWidget);
      await leaveRoom(tester);
    });

    testWidgets('offline: it says what will happen, and a hand-in that waits never reads as handed in', (tester) async {
      var down = true;
      var arrived = false;
      final api = await studentApi({
        'POST $_submit': (o) async {
          if (down) return FakeResponse.error(503, 'common.errUnavailable');
          arrived = true;
          return json(receipt());
        },
        'GET /activities/q1/my-response': (o) async => json(arrived ? _handedIn(_now, text: '答') : mine(const [])),
      }, exam: roomExam());
      await openRoom(tester, api);
      await tester.enterText(keyed('exam-text'), '答');
      await _toReview(tester);
      await _offline(tester, api);
      expect(keyed('offline'), findsOneWidget);
      await tapKey(tester, 'exam-hand-in');
      final first = _sent(api);
      expect(keyed('outbox-waiting').hitTestable(), findsOneWidget);
      expect(keyed('exam-review'), findsOneWidget);
      expect(keyed('exam-submitted'), findsNothing);
      expect(keyed('submitted-receipt'), findsNothing);
      expect(find.textContaining('已交卷'), findsNothing);

      // Pressed again while it waits: that one goes, not another.
      expect(find.descendant(of: keyed('exam-hand-in'), matching: find.text('立即重送')), findsOneWidget);
      down = false;
      await tapKey(tester, 'exam-hand-in');
      await _online(tester, api);
      expect(_sent(api), first + 1);
      expect({for (final c in api.calls('POST', _submit)) c.headers['Idempotency-Key']}, hasLength(1));
      expect(keyed('exam-review'), findsNothing);
      expect(keyed('exam-submitted'), findsOneWidget);
      await leaveRoom(tester);
    });
  });

  group('one hand-in only', () {
    testWidgets('time up on the review: sent once, and nothing is left to press', (tester) async {
      final api = await studentApi({'POST $_submit': (o) async => json(receipt())}, exam: roomExam(pageSize: null));
      await openRoom(tester, api);
      await tapKey(tester, 'exam-submit');
      final press = _press(tester);
      // Set only now: a slow machine must not reach the end before the review is open.
      final endsAt = _now + 300;
      api.live.last.push('activity.updated', seq: 5, data: {'activity_id': 'q1', 'run_no': 1, 'ends_at': endsAt});
      await tester.pump();
      await _runOut(tester, endsAt);
      // The new end is counted down from the frame after it was heard.
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(_sent(api), 1);
      await press();
      await tester.pumpAndSettle();
      expect(_sent(api), 1);
      expect(keyed('exam-hand-in'), findsNothing);
      expect(keyed('exam-submitted'), findsOneWidget);
      await leaveRoom(tester);
    });

    testWidgets('time up and a press before the next frame, the answer still on its way', (tester) async {
      // The end is far off and the countdown is told by hand: on the real clock a slow machine would get there first.
      final answer = Completer<FakeResponse>();
      final api = await studentApi({'POST $_submit': (o) => answer.future}, exam: roomExam(pageSize: null));
      await openRoom(tester, api);
      await tapKey(tester, 'exam-submit');
      final countdown = tester.widget<Countdown>(find.byType(Countdown));
      final press = _press(tester);
      countdown.onDone!();
      await press();
      await press();
      countdown.onDone!();
      await tester.pump(const Duration(milliseconds: 100));
      expect(_sent(api), 1);
      answer.complete(json(receipt()));
      await tester.pumpAndSettle();
      expect(_sent(api), 1);
      expect(keyed('exam-submitted'), findsOneWidget);
      await leaveRoom(tester);
    });

    testWidgets('a double press, then time up', (tester) async {
      final answer = Completer<FakeResponse>();
      final api = await studentApi({'POST $_submit': (o) => answer.future}, exam: roomExam(pageSize: null));
      await openRoom(tester, api);
      // Twice on "review" does not hand in: the button is not where the other one was.
      final review = tester.getCenter(keyed('exam-submit'));
      await tester.tapAt(review);
      await tester.pump();
      await tester.tapAt(review);
      await tester.pumpAndSettle();
      expect(_sent(api), 0);
      expect(keyed('exam-review'), findsOneWidget);

      final countdown = tester.widget<Countdown>(find.byType(Countdown));
      final press = _press(tester);
      await press();
      await press();
      await tester.pump();
      await press();
      countdown.onDone!();
      await tester.pump(const Duration(milliseconds: 100));
      expect(_sent(api), 1);
      answer.complete(json(receipt()));
      await tester.pumpAndSettle();
      countdown.onDone!();
      await tester.pumpAndSettle();
      expect(_sent(api), 1);
      await leaveRoom(tester);
    });

    testWidgets('time up while a hand-in waits in the outbox, and the read after it is slow', (tester) async {
      var down = true;
      var slow = false;
      final read = Completer<void>();
      final api = await studentApi({
        'POST $_submit': (o) async => down ? FakeResponse.error(503, 'common.errUnavailable') : json(receipt()),
        'GET /activities/q1': (o) async {
          if (slow) await read.future;
          return json(roomExam(pageSize: null));
        },
      });
      await openRoom(tester, api);
      await tester.enterText(keyed('exam-text'), '答');
      await tapKey(tester, 'exam-submit');
      await tapKey(tester, 'exam-hand-in');
      await _exhaust(tester);
      expect(keyed('outbox-waiting'), findsOneWidget);
      final first = _sent(api);
      final countdown = tester.widget<Countdown>(find.byType(Countdown));
      down = false;
      final press = _press(tester);
      await press();
      countdown.onDone!();
      await tester.pump(const Duration(milliseconds: 50));
      slow = true;
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));
      countdown.onDone!();
      await tester.pump(const Duration(milliseconds: 100));
      read.complete();
      await tester.pumpAndSettle();
      expect(_sent(api), first + 1);
      expect({for (final c in api.calls('POST', _submit)) c.headers['Idempotency-Key']}, hasLength(1));
      await leaveRoom(tester);
    });

    testWidgets('delivered in the background, the paper not read again yet: it reads as handed in, and time up sends nothing', (
      tester,
    ) async {
      var down = true;
      final read = Completer<void>();
      var reads = 0;
      final api = await studentApi({
        'POST $_submit': (o) async => down ? FakeResponse.error(503, 'common.errUnavailable') : json(receipt()),
        'GET /activities/q1/my-response': (o) async {
          // The outbox asks once before it sends again; the page's own read after that hangs.
          if (!down && ++reads > 1) await read.future;
          return json(mine(const []));
        },
      }, exam: roomExam(pageSize: null));
      await openRoom(tester, api);
      await tester.enterText(keyed('exam-text'), '答');
      await tapKey(tester, 'exam-submit');
      final countdown = tester.widget<Countdown>(find.byType(Countdown));
      await tapKey(tester, 'exam-hand-in');
      await _exhaust(tester);
      final first = _sent(api);
      down = false;
      await tester.tap(keyed('exam-hand-in'));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));
      expect(_sent(api), first + 1);
      expect(keyed('exam-submitted'), findsOneWidget);
      countdown.onDone!();
      await tester.pump(const Duration(milliseconds: 100));
      expect(_sent(api), first + 1);
      read.complete();
      await tester.pump(const Duration(seconds: 1));
      await leaveRoom(tester);
    });

    testWidgets('the teacher ends it on the review: once if something was written, else nothing', (tester) async {
      for (final wrote in [true, false]) {
        final api = await studentApi({'POST $_submit': (o) async => json(receipt())}, exam: roomExam());
        await openRoom(tester, api);
        if (wrote) await tester.enterText(keyed('exam-text'), '答');
        await tapKey(tester, 'exam-mark');
        await _toReview(tester);
        final press = _press(tester);
        teacherEnds(api);
        await press();
        await tester.pump(const Duration(seconds: 1));
        await press();
        await tester.pump(const Duration(seconds: 1));
        // The press came first, or the end did: one of them.
        expect(_sent(api), lessThanOrEqualTo(1));
        if (wrote) expect(_sent(api), 1);
        expect(keyed('exam-review'), findsNothing);
        await leaveRoom(tester);
        SharedPreferences.setMockInitialValues({});
      }
      final api = await studentApi({'POST $_submit': (o) async => json(receipt())}, exam: roomExam());
      await openRoom(tester, api);
      await tapKey(tester, 'exam-mark');
      await _toReview(tester);
      teacherEnds(api);
      await tester.pump(const Duration(seconds: 2));
      expect(_sent(api), 0);
      expect(keyed('exam-review'), findsNothing);
      await leaveRoom(tester);
    });

    testWidgets('time up with the time hidden: sent once', (tester) async {
      // The time can be hidden until five minutes before the end: the clock of the server moves on instead.
      final endsAt = _now + 302000;
      final api = await studentApi({'POST $_submit': (o) async => json(receipt())}, exam: roomExam(endsAt: endsAt));
      await openRoom(tester, api, live: roomLive(endsAt: endsAt));
      await tester.enterText(keyed('exam-text'), '答');
      await tapKey(tester, 'exam-time-hide');
      await tapKey(tester, 'exam-page-next');
      expect(find.byType(Countdown), findsNothing);
      api.live.last.push(
        'snapshot',
        seq: 5,
        ts: _now + 303000,
        data: {
          'server_now': _now + 303000,
          'attendance': <Object>[],
          'activities': [roomLive(endsAt: endsAt)],
        },
      );
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      await tester.pumpAndSettle();
      expect(_sent(api), 1);
      expect(keyed('exam-submitted'), findsOneWidget);
      await leaveRoom(tester);
    });
  });

  group('the receipt', () {
    testWidgets('comes first, says when, how much and what follows, has the focus, and all answers are below it', (tester) async {
      final semantics = tester.ensureSemantics();
      final api = await studentApi({'POST $_submit': (o) async => json(receipt())}, exam: roomExam());
      await openRoom(tester, api);
      await tester.enterText(keyed('exam-text'), '答');
      await _toReview(tester);
      await tapKey(tester, 'exam-hand-in');
      final card = keyed('submitted-receipt');
      expect(find.descendant(of: card, matching: keyed('exam-submitted')), findsOneWidget);
      expect(find.descendant(of: card, matching: find.text('已交卷')), findsOneWidget);
      // Exam title appears inside the receipt and is not repeated below it.
      expect(find.text('期中考'), findsOneWidget);
      expect(find.descendant(of: card, matching: find.text('期中考')), findsOneWidget);
      expect(keyed('exam-chip'), findsNothing);
      expect(find.descendant(of: card, matching: find.text('10:05:00')), findsOneWidget);
      expect(find.descendant(of: card, matching: find.text('1 / 5')), findsOneWidget);
      expect(find.descendant(of: card, matching: find.text('25 分')), findsOneWidget);
      expect(find.descendant(of: card, matching: find.text('教師公布後可查看得分與詳解。')), findsOneWidget);
      expect(find.descendant(of: card, matching: find.text('交卷後無法再修改答案。')), findsOneWidget);
      expect(find.descendant(of: card, matching: find.textContaining('仍可修改')), findsNothing);
      expect(tester.getTopLeft(keyed('exam-submitted')).dy, lessThan(tester.getTopLeft(find.text('期中考')).dy));
      expect(tester.getTopLeft(find.text('期中考')).dy, lessThan(tester.getTopLeft(find.text('10:05:00')).dy));
      expect(tester.getTopLeft(find.text('10:05:00')).dy, lessThan(tester.getTopLeft(find.text('教師公布後可查看得分與詳解。')).dy));
      expect(find.text('我的作答'), findsOneWidget);
      expect(tester.getTopLeft(card).dy, lessThan(tester.getTopLeft(find.text('我的作答')).dy));
      for (final q in ['題 A', '題 B', '題 C', '題 D', '題 E']) {
        expect(find.text(q), findsOneWidget);
        expect(tester.getTopLeft(find.text('我的作答')).dy, lessThan(tester.getTopLeft(find.text(q)).dy));
      }
      final node = tester.getSemantics(keyed('exam-submitted'));
      expect(node.label, contains('已交卷'));
      expect(node.label, contains('期中考'));
      expect(node.label, contains('10:05:00'));
      expect(node.label, contains('1 / 5'));
      expect(node.label, contains('教師公布後可查看得分與詳解。'));
      expect(node.flagsCollection.isFocused, Tristate.isTrue);
      expect(node.flagsCollection.isLiveRegion, isTrue);
      await leaveRoom(tester);
      semantics.dispose();
    });

    testWidgets('after the exam closed: shows closed results notice, keeps rows and my answers, no duplicate title', (tester) async {
      final at = DateTime.utc(2026, 11, 22, 2, 5).millisecondsSinceEpoch;
      final api = await studentApi(
        {
          'GET /activities/q1/my-response': (o) async => json({
            ...mine([
              {
                'item_id': 'i4',
                'answer': {'text': '答'},
                'rev': 1,
                'submitted_at': at,
              },
            ], submission: submissionJson(status: 'submitted', submittedAt: at)),
            'source': 'd1',
            'phase': 'closed',
          }),
        },
        exam: {
          ...roomExam(status: 'closed'),
          'my_submission': submissionJson(status: 'submitted', submittedAt: at),
        },
      );
      await bootApp(tester, api, location: '/courses/c1/activities/q1', settle: false, size: const Size(600, 1600));
      await connectLive(tester, api);
      final card = keyed('submitted-receipt');
      expect(card, findsOneWidget);
      expect(find.text('期中考'), findsOneWidget);
      expect(keyed('exam-chip'), findsNothing);
      expect(find.descendant(of: card, matching: find.text('10:05:00')), findsOneWidget);
      expect(find.descendant(of: card, matching: find.text('1 / 5')), findsOneWidget);
      expect(find.descendant(of: card, matching: find.text('25 分')), findsOneWidget);
      expect(find.descendant(of: card, matching: keyed('exam-closed')), findsOneWidget);
      expect(find.text('交卷後無法再修改答案。'), findsNothing);
      expect(find.text('我的作答'), findsOneWidget);
      await leaveRoom(tester);
    });

    testWidgets('with an early score: shows the score and pending note inside the receipt', (tester) async {
      final api = await studentApi({
        'POST $_submit': (o) async => json({
          ...receipt(),
          'early_score': {'score': 10, 'max': 25, 'pending_items': 2},
        }),
      }, exam: roomExam());
      await openRoom(tester, api);
      await tester.enterText(keyed('exam-text'), '答');
      await _toReview(tester);
      await tapKey(tester, 'exam-hand-in');
      final card = keyed('submitted-receipt');
      expect(find.descendant(of: card, matching: find.text('目前得分')), findsOneWidget);
      expect(find.descendant(of: card, matching: keyed('exam-early-score')), findsOneWidget);
      expect(find.text('10 / 25 分'), findsOneWidget);
      expect(find.descendant(of: card, matching: keyed('exam-early-pending')), findsOneWidget);
      expect(find.text('還有 2 題等待教師批改，得分可能會改變。'), findsOneWidget);
      expect(tester.getTopLeft(find.text('10:05:00')).dy, lessThan(tester.getTopLeft(keyed('exam-early-score')).dy));
      expect(tester.getTopLeft(keyed('exam-early-score')).dy, lessThan(tester.getTopLeft(find.text('教師公布後可查看得分與詳解。')).dy));
      await leaveRoom(tester);
    });

    testWidgets('review == "score": withholds answered count, questions, and section heading', (tester) async {
      final exam = roomExam();
      (exam['exam']! as Map<String, Object?>)['review'] = 'score';
      final api = await studentApi({'POST $_submit': (o) async => json(receipt())}, exam: exam);
      await openRoom(tester, api);
      await tester.enterText(keyed('exam-text'), '答');
      await _toReview(tester);
      await tapKey(tester, 'exam-hand-in');
      final card = keyed('submitted-receipt');
      expect(card, findsOneWidget);
      expect(find.text('期中考'), findsOneWidget);
      expect(keyed('exam-chip'), findsNothing);
      expect(find.text('已作答'), findsNothing);
      expect(find.descendant(of: card, matching: find.text('題數')), findsOneWidget);
      expect(find.descendant(of: card, matching: find.text('5')), findsOneWidget);
      expect(find.descendant(of: card, matching: keyed('exam-no-questions')), findsOneWidget);
      expect(find.text('我的作答'), findsNothing);
      expect(find.text('題 A'), findsNothing);
      await leaveRoom(tester);

      // Revealed with review == 'score': shows total score sibling card, still no questions or heading.
      final at = DateTime.utc(2026, 11, 22, 2, 5).millisecondsSinceEpoch;
      final closed = roomExam(status: 'closed');
      (closed['exam']! as Map<String, Object?>)['review'] = 'score';
      closed['revealed'] = true;
      closed['my_submission'] = submissionJson(status: 'graded', submittedAt: at, total: 15);
      final revealedApi = await studentApi({
        'GET /activities/q1/my-response': (o) async => json({
          ...mine(
            const [],
            submission: submissionJson(status: 'graded', submittedAt: at, total: 15),
          ),
          'source': 'd1',
          'phase': 'closed',
        }),
      }, exam: closed);
      await bootApp(tester, revealedApi, location: '/courses/c1/activities/q1', settle: false, size: const Size(600, 1600));
      await connectLive(tester, revealedApi);
      expect(keyed('submitted-receipt'), findsOneWidget);
      expect(keyed('exam-result'), findsOneWidget);
      expect(tester.widget<Text>(keyed('exam-total-score')).data, '15 / 25 分');
      expect(find.textContaining('自動'), findsNothing);
      expect(find.text('我的作答'), findsNothing);
      await leaveRoom(tester);
    });

    testWidgets('my answers could not be read: no count is made up', (tester) async {
      final api = await studentApi(
        {'GET /activities/q1/my-response': (o) async => FakeResponse.error(403, 'common.errForbidden')},
        exam: {
          ...roomExam(),
          'my_submission': submissionJson(status: 'submitted', submittedAt: _now),
        },
      );
      await openRoom(tester, api);
      expect(keyed('exam-submitted'), findsOneWidget);
      expect(find.text('已作答'), findsNothing);
      expect(find.textContaining('已作答 0'), findsNothing);
      expect(find.text('題數'), findsOneWidget);
      await leaveRoom(tester);
    });
  });

  testWidgets('high contrast colours and heavier lines, narrow with large text: no overflow', (tester) async {
    final focus = FocusNode();
    addTearDown(focus.dispose);
    tester.view.physicalSize = const Size(320, 1600) * tester.view.devicePixelRatio;
    addTearDown(tester.view.resetPhysicalSize);
    for (final child in [
      ExamReview(
        focus: focus,
        questions: [for (var i = 0; i < 40; i++) (answered: i.isEven, marked: i % 3 == 0, onPage: false)],
        onQuestion: (_) {},
        message: const SizedBox.shrink(),
        handIn: UButton(onPressed: () {}, label: const Text('交卷')),
      ),
      ExamReceipt(
        focus: focus,
        heading: '已交卷',
        examTitle: '期中評量與綜合測驗（甲班）',
        rows: const [
          (label: '交卷時間', value: '10:05:00', note: '課程時間 11:05（東京）'),
          (label: '已作答', value: '20 / 40', note: null),
          (label: '總分', value: '100 分', note: null),
        ],
        earlyLabel: '目前得分',
        earlyScore: '60 / 100 分',
        earlyPending: '還有 5 題等待教師批改，得分可能會改變。',
        footer: const [Text('教師公布後可查看得分與詳解。'), Text('交卷後無法再修改答案。')],
      ),
    ]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.projector(),
          locale: const Locale('zh'),
          localizationsDelegates: const [AppLocalizations.delegate, ...GlobalMaterialLocalizations.delegates],
          supportedLocales: AppLocalizations.supportedLocales,
          home: MediaQuery(
            data: const MediaQueryData(size: Size(320, 1600), textScaler: TextScaler.linear(2)),
            child: Scaffold(
              body: SingleChildScrollView(padding: const EdgeInsets.all(16), child: child),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
    }
  });

  for (final (name, size, scale, dark) in [
    ('small phone, large text', const Size(320, 568), 2.0, false),
    ('small phone, large text, dark', const Size(320, 568), 2.0, true),
    ('phone on its side', const Size(568, 320), 1.0, false),
    ('phone on its side, large text', const Size(568, 320), 2.0, false),
    ('wide, large text', const Size(1024, 700), 2.0, true),
  ]) {
    testWidgets('$name: no overflow on the review or the receipt', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      tester.platformDispatcher.platformBrightnessTestValue = dark ? Brightness.dark : Brightness.light;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      final api = await studentApi({
        'GET /activities/q1/exam-entry': (o) async => json(entryJson(state: 'started')),
        'GET /activities/q1/my-response': (o) async => json(mine(const [])),
        'POST $_submit': (o) async => json(receipt()),
      }, exam: roomExam());
      await openRoom(tester, api, size: size);
      await tapKey(tester, 'exam-mark');
      await _toReview(tester);
      expect(keyed('exam-review'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _offline(tester, api);
      expect(tester.takeException(), isNull);
      await _online(tester, api);
      await tapKey(tester, 'exam-hand-in');
      expect(keyed('exam-submitted'), findsOneWidget);
      expect(find.text('期中考'), findsOneWidget);
      expect(keyed('exam-chip'), findsNothing);
      expect(tester.takeException(), isNull);
      await leaveRoom(tester);
    });
  }
}
