import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unicou_app/features/exam/exam_focus.dart';
import 'package:unicou_app/features/exam/exam_item_activity.dart';
import 'package:unicou_app/features/question_types/hotspot_view.dart';

import '../../helpers/fake_api.dart';
import '../live/answering_ext_test.dart' show pickPng;
import 'exam_answer_test.dart' show mine, receipt, studentApi, tapKey;
import 'exam_fixtures.dart';
import 'exam_room_test.dart' show keyed, leaveRoom, openRoom, roomLive, teacherEnds;

/// One whose counting fails.
class _Broken extends ExamItemActivity {
  @override
  void changed(String itemId) => throw StateError('broken');

  @override
  void typed(String itemId) => throw StateError('broken');
}

/// Time and changes per question (exam integrity spec): the active question counts, for a minute after the last sign of it.
void main() {
  late int now;
  late ExamItemActivity a;

  setUp(() {
    now = 5000;
    a = ExamItemActivity(elapsed: () => now)..running = true;
  });

  Map<String, (int, int)> totals([ExamItemActivity? of]) => {
    for (final t in (of ?? a).totals()) t['item_id']! as String: (t['ms']! as int, t['changes']! as int),
  };

  test('the active question gets the time, each its own from the moment it is active', () {
    now += 4000;
    expect(a.totals(), isEmpty);
    a.active('i1');
    now += 30000;
    expect(a.totals(), [
      {'item_id': 'i1', 'ms': 30000, 'changes': 0},
    ]);
    a.active('i2');
    now += 2000;
    a.active(null);
    now += 9000;
    a.active('i1');
    now += 1000;
    expect(totals(), {'i1': (31000, 0), 'i2': (2000, 0)});
  });

  test('nothing while it does not run', () {
    a.active('i1');
    now += 10000;
    a.running = false;
    now += 20000;
    a.active('i2');
    now += 5000;
    expect(totals(), {'i1': (10000, 0)});
    a.running = true;
    now += 3000;
    expect(totals(), {'i1': (10000, 0), 'i2': (3000, 0)});
  });

  test('no more than a minute after the last sign, also after hours asleep', () {
    a.active('i1');
    now += 50000;
    a.active('i1');
    now += 59000;
    expect(totals(), {'i1': (109000, 0)});
    // Nothing is asked for meanwhile: the device slept.
    now += 8 * 3600000;
    a.active('i1');
    now += 1000;
    expect(totals(), {'i1': (111000, 0)});
    now += 8 * 3600000;
    a.changed('i2');
    expect(totals(), {'i1': (170000, 0), 'i2': (0, 1)});
    // Neither asking nor running again is a sign.
    now += 70000;
    a
      ..totals()
      ..running = false
      ..running = true;
    now += 5000;
    expect(totals()['i2'], (60000, 1));
  });

  test('a change makes its question the active one', () {
    a.active('i1');
    now += 1000;
    a.changed('i2');
    now += 2000;
    a.changed('i2');
    expect(totals(), {'i1': (1000, 0), 'i2': (2000, 2)});
  });

  test('a picture that arrives is a change of its question, but no sign of the student', () {
    a.active('i1');
    now += 50000;
    a.arrived('i2');
    now += 50000;
    expect(totals(), {'i1': (60000, 0), 'i2': (0, 1)});
  });

  test('typing is one change until it rests for two seconds, or something else happens', () {
    for (var i = 0; i < 5; i++) {
      a.typed('i1');
      now += 1999;
    }
    expect(totals(), {'i1': (9995, 1)});
    now += 1;
    a.typed('i1');
    expect(totals()['i1']!.$2, 2);
    a
      ..typed('i2')
      ..typed('i1');
    expect(totals(), {'i1': (9996, 3), 'i2': (0, 1)});
    a
      ..changed('i1')
      ..typed('i1');
    expect(totals()['i1']!.$2, 5);
    // Every key is a sign.
    for (var i = 0; i < 100; i++) {
      now += 1000;
      a.typed('i1');
    }
    expect(totals()['i1'], (109996, 5));
  });

  test('goes on from what was kept', () {
    a
      ..active('i1')
      ..changed('i2');
    now += 7000;
    final kept = jsonDecode(jsonEncode(a.toJson())) as Map<String, dynamic>;
    now = 0;
    final again = ExamItemActivity(elapsed: () => now)
      ..running = true
      ..active('i2');
    now += 5000;
    // Read a moment after the paper opened.
    again.restore(kept);
    expect(totals(again), {'i2': (12000, 1)});
    again.changed('i3');
    now += 1000;
    expect(totals(again), {'i2': (12000, 1), 'i3': (1000, 1)});
  });

  test('what was kept can be anything; no more is told than the server takes', () {
    a.restore({
      'a': [1e12, 1e12],
      'b': [-5, -5],
      'c': 'x',
      'd': [1],
      'e': null,
      'f': [1.5, 2],
    });
    a.changed('a');
    expect(totals(), {'a': (86400000, 100000), 'f': (1, 2)});
    for (var i = 0; i < 150; i++) {
      a.changed('q$i');
    }
    expect(a.totals(), hasLength(100));
    expect(totals(), contains('a'));
  });

  group('on the paper', () {
    /// One of every kind the paper has an answer for.
    final items = [
      examItem('t', type: 'text', prompt: '題 T', withKey: false),
      {...examItem('s', prompt: '題 S', withKey: false), 'allow_other': true},
      examItem('m', type: 'multi', prompt: '題 M', withKey: false),
      examItem('n', type: 'numeric', prompt: '題 N', withKey: false),
      {...examItem('h', type: 'hotspot', prompt: '題 H', withKey: false), 'media_file_id': 'f9'},
      examItem('p', type: 'image', prompt: '題 P', withKey: false),
    ];

    /// The trackers made; the view may be built anew on the way in, so the last one counts.
    late List<ExamItemActivity> made;
    late List<Map<String, Object?>> events;
    late ExamFocusControl focus;

    /// The bodies of the drafts and hand-ins, how often a report came, the server's answer to it, and what an upload waits for.
    late List<Map<String, dynamic>> written;
    late FakeApi api;
    late int reports;
    String? refusal;
    Future<void>? uploading;

    setUp(() {
      written = [];
      reports = 0;
      refusal = null;
      uploading = null;
      SharedPreferences.setMockInitialValues({'uc.v1.g.exam_monitor_ack.q1': 's1:1'});
      made = [];
      events = [];
    });

    Future<void> open(
      WidgetTester tester, {
      Object? pageSize = 1,
      bool monitor = true,
      List<Map<String, Object?>> answers = const [],
      Map<String, Object?>? draft,
      Duration left = const Duration(minutes: 10),
      ExamItemActivity Function()? tracker,
      List<Override> extra = const [],
      Routes routes = const {},
    }) async {
      final endsAt = DateTime.now().millisecondsSinceEpoch + left.inMilliseconds;
      api = await studentApi(
        {
          'GET /activities/q1/my-response': (o) async => json(mine(answers)),
          'GET /activities/q1/draft': (o) async => json({'draft': draft}),
          'PUT /activities/q1/draft': (o) async {
            written.add(bodyOf(o));
            return json({'seq': bodyOf(o)['seq'], 'stored': true, 'beat': true});
          },
          'POST /activities/q1/submission': (o) async {
            written.add(bodyOf(o));
            return json(receipt());
          },
          'POST /activities/q1/monitor-events': (o) async {
            reports++;
            events.addAll((bodyOf(o)['events'] as List).cast<Map<String, Object?>>());
            if (refusal case final code?) return FakeResponse.error(409, code);
            return json({'stored': 1, 'suspicious_after_ms': 5000});
          },
          'POST /uploads': (o) async =>
              json({'file_id': 'f1', 'upload_url': '/api/v1/uploads/f1', 'upload_token': 'tok', 'expires_in': 900, 'max_bytes': 1}, 201),
          'PUT /uploads/f1': (o) async {
            await uploading;
            return json({'file_id': 'f1', 'size': 1}, 201);
          },
          ...routes,
        },
        exam: examJson(
          student: true,
          items: items,
          endsAt: endsAt,
          mySubmission: submissionJson(),
          exam: {'multi_scoring': 'all_or_nothing', 'page_size': pageSize, if (monitor) 'monitor': true, 'cover_on_blur': true},
        ),
      );
      await openRoom(
        tester,
        api,
        size: const Size(600, 2600),
        live: roomLive(endsAt: endsAt),
        extra: [
          examItemActivityProvider.overrideWithValue(() {
            made.add(tracker?.call() ?? ExamItemActivity(elapsed: () => now));
            return made.last;
          }),
          examFocusProvider.overrideWithValue(
            () => focus = ExamFocusControl(windowed: true, focused: () => true, browser: false, listen: false),
          ),
          ...extra,
        ],
      );
    }

    Map<String, (int, int)> told() => {
      for (final i in (events.lastWhere((e) => e['kind'] == 'items')['items']! as List).cast<Map<String, Object?>>())
        i['item_id']! as String: (i['ms']! as int, i['changes']! as int),
    };

    testWidgets('one question on a page: that one has the time, the review none; told at the end', (tester) async {
      await open(tester);
      now += 10000;
      await tapKey(tester, 'exam-page-next');
      now += 7000;
      await tapKey(tester, 'exam-list-open');
      await tapKey(tester, 'exam-list-item-5');
      now += 3000;
      await tapKey(tester, 'exam-submit');
      now += 20000;
      expect(totals(made.last), {'t': (10000, 0), 's': (7000, 0), 'p': (3000, 0)});
      await tapKey(tester, 'exam-review-back');
      now += 1000;
      await tapKey(tester, 'exam-submit');
      await tapKey(tester, 'exam-hand-in');
      now += 5000;
      expect(told(), {'t': (10000, 0), 's': (7000, 0), 'p': (4000, 0)});
      expect(totals(made.last), told());
      await leaveRoom(tester);
      await tester.pump(const Duration(minutes: 1));
      expect(events.where((e) => e['kind'] == 'items'), hasLength(1));
    });

    testWidgets('several on a page: the one last touched or jumped to, and only while it is there', (tester) async {
      await open(tester, pageSize: 3);
      now += 10000;
      expect(totals(made.last), isEmpty);
      await tester.tap(find.text('題 M'));
      now += 4000;
      await tester.showKeyboard(keyed('exam-text'));
      await tester.pump();
      now += 2000;
      await tapKey(tester, 'exam-page-next');
      now += 9000;
      expect(totals(made.last), {'m': (4000, 0), 't': (2000, 0)});
      await tapKey(tester, 'exam-list-open');
      await tapKey(tester, 'exam-list-item-1');
      now += 5000;
      expect(totals(made.last), {'m': (4000, 0), 't': (2000, 0), 's': (5000, 0)});
      await leaveRoom(tester);
      await tester.pump(const Duration(minutes: 1));
    });

    testWidgets('every kind of answer counts its changes', (tester) async {
      await open(tester, pageSize: null, extra: [pickPng]);
      Map<String, int> changes() => {for (final MapEntry(:key, :value) in totals(made.last).entries) key: value.$2};
      // Typing without a rest is one.
      for (final text in ['a', 'ab', 'abc']) {
        await tester.enterText(keyed('exam-text'), text);
        now += 500;
      }
      now += 2000;
      await tester.enterText(keyed('exam-text'), 'abcd');
      await tester.pump();
      expect(changes(), {'t': 2});
      await tapKey(tester, 'item1-exam-option-0');
      // The same once more changes nothing.
      await tapKey(tester, 'item1-exam-option-0');
      expect(changes()['s'], 1);
      await tapKey(tester, 'item1-exam-option-other');
      await tester.enterText(keyed('item1-exam-answer-other'), 'x');
      expect(changes()['s'], 3);
      await tapKey(tester, 'item2-exam-option-0');
      await tapKey(tester, 'item2-exam-option-1');
      await tapKey(tester, 'item2-exam-option-1');
      expect(changes()['m'], 3);
      await tester.enterText(keyed('item3-exam-number'), '7');
      expect(changes()['n'], 1);
      tester.widget<HotspotImage>(keyed('item4-exam-hotspot')).onTap!((x: 0.5, y: 0.5), 1);
      expect(changes()['h'], 1);
      await tester.ensureVisible(keyed('item5-exam-image-pick'));
      await tester.tap(keyed('item5-exam-image-pick'));
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 400));
      }
      if (keyed('pick-gallery').evaluate().isNotEmpty) await tester.tap(keyed('pick-gallery'));
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 400));
      }
      expect(changes()['p'], 1);
      await tester.enterText(keyed('item5-exam-note'), 'note');
      expect(changes()['p'], 2);
      await tester.tap(keyed('item5-exam-image-remove'));
      await tester.pump();
      expect(changes(), {'t': 2, 's': 3, 'm': 3, 'n': 1, 'h': 1, 'p': 3});
      await leaveRoom(tester);
      await tester.pump(const Duration(minutes: 1));
    });

    testWidgets('a picture that finishes uploading on another page is a change, and the time stays where the student is', (tester) async {
      final gate = Completer<void>();
      uploading = gate.future;
      await open(tester, pageSize: 3, extra: [pickPng]);
      await tapKey(tester, 'exam-list-open');
      await tapKey(tester, 'exam-list-item-5');
      now += 2000;
      await tester.tap(keyed('item5-exam-image-pick'));
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 400));
      }
      if (keyed('pick-gallery').evaluate().isNotEmpty) await tester.tap(keyed('pick-gallery'));
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 400));
      }
      await tapKey(tester, 'exam-list-open');
      await tapKey(tester, 'exam-list-item-0');
      now += 3000;
      expect(totals(made.last), {'p': (2000, 0), 't': (3000, 0)});
      gate.complete();
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 400));
      }
      now += 4000;
      expect(totals(made.last), {'p': (2000, 1), 't': (7000, 0)});
      await leaveRoom(tester);
      await tester.pump(const Duration(minutes: 1));
    });

    for (final reopened in [false, true]) {
      testWidgets('a picture that missed a hand-in ${reopened ? 'given more time' : 'turned away'} is counted when it joins the paper', (
        tester,
      ) async {
        final gate = Completer<void>();
        uploading = gate.future;
        final endsAt = DateTime.now().millisecondsSinceEpoch + const Duration(minutes: 10).inMilliseconds;
        FakeResponse? answer = FakeResponse.error(503, 'common.errUnavailable');
        var makeup = false;
        await open(
          tester,
          pageSize: null,
          extra: [pickPng],
          routes: {
            'POST /activities/q1/submission': (o) async => answer!,
            'GET /activities/q1': (o) async => json({
              ...examJson(
                student: true,
                items: items,
                endsAt: endsAt,
                mySubmission: submissionJson(),
                exam: const {'multi_scoring': 'all_or_nothing', 'monitor': true},
              ),
              if (makeup) 'my_window': {'state': 'makeup', 'ends_at': endsAt + 600000},
              if (makeup) 'my_ends_at': endsAt + 600000,
            }),
          },
        );
        await tester.ensureVisible(keyed('item5-exam-image-pick'));
        await tester.tap(keyed('item5-exam-image-pick'));
        for (var i = 0; i < 4; i++) {
          await tester.pump(const Duration(milliseconds: 400));
        }
        if (keyed('pick-gallery').evaluate().isNotEmpty) await tester.tap(keyed('pick-gallery'));
        for (var i = 0; i < 4; i++) {
          await tester.pump(const Duration(milliseconds: 400));
        }
        await tapKey(tester, 'exam-submit');
        await tapKey(tester, 'exam-hand-in');
        for (var i = 0; i < 12; i++) {
          await tester.pump(const Duration(seconds: 1));
        }
        await tapKey(tester, 'exam-review-back');
        gate.complete();
        for (var i = 0; i < 4; i++) {
          await tester.pump(const Duration(milliseconds: 400));
        }
        expect(keyed('item5-exam-image-late'), findsOneWidget);
        expect(totals(made.last)['p']?.$2 ?? 0, 0);
        if (reopened) {
          makeup = true;
        } else {
          answer = FakeResponse.error(409, 'live.errClosed');
        }
        for (var i = 0; i < 90; i++) {
          await tester.pump(const Duration(seconds: 1));
        }
        expect(keyed('item5-exam-image-late'), findsNothing);
        expect(totals(made.last)['p']?.$2, 1);
        await leaveRoom(tester);
        await tester.pump(const Duration(minutes: 1));
      });
    }

    testWidgets('a failure of what counts costs no answer', (tester) async {
      await open(tester, pageSize: null, tracker: _Broken.new);
      await tester.enterText(keyed('exam-text'), 'abc');
      expect(tester.takeException(), isStateError);
      await tapKey(tester, 'item1-exam-option-0');
      expect(tester.takeException(), isStateError);
      teacherEnds(api);
      await tester.pump(const Duration(milliseconds: 200));
      expect(jsonEncode(written.last['answers']), allOf(contains('abc'), contains('"item_id":"s"')));
      await leaveRoom(tester);
      await tester.pump(const Duration(minutes: 1));
    });

    for (final byTeacher in [false, true]) {
      testWidgets('${byTeacher ? 'the teacher ends the exam' : 'the time is up'}: the last report goes once, though refused', (
        tester,
      ) async {
        await open(tester, left: byTeacher ? const Duration(minutes: 10) : const Duration(seconds: 4));
        now += 5000;
        await tester.enterText(keyed('exam-text'), 'abc');
        final before = reports;
        refusal = 'exam.errMonitorClosed';
        if (byTeacher) {
          teacherEnds(api);
        } else {
          await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 4)));
        }
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(seconds: 1));
        }
        expect(jsonEncode(written.last), contains('abc'));
        expect(told(), {'t': (5000, 1)});
        expect(reports, before + 1);
        await tester.pump(const Duration(minutes: 10));
        expect(reports, before + 1);
        await leaveRoom(tester);
        await tester.pump(const Duration(minutes: 1));
        expect(reports, before + 1);
      });
    }

    testWidgets('answers brought back are no change', (tester) async {
      await open(
        tester,
        pageSize: null,
        draft: {
          'seq': 3,
          'saved_at': 1,
          'answers': [
            {
              'item_id': 't',
              'answer': {'text': '從前寫的'},
            },
          ],
        },
      );
      expect(find.text('從前寫的'), findsOneWidget);
      expect(totals(made.last), isEmpty);
      await leaveRoom(tester);
      await tester.pump(const Duration(minutes: 1));
    });

    testWidgets('no time while it is covered or out of view', (tester) async {
      await open(tester);
      now += 1000;
      focus.onLifecycle(AppLifecycleState.inactive);
      await tester.pump(examBlurDelay);
      now += 30000;
      expect(totals(made.last), {'t': (1000, 0)});
      focus.onFocus();
      await tester.pump(examBlurSettle);
      await tester.pumpAndSettle();
      now += 2000;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      now += 30000;
      expect(totals(made.last), {'t': (3000, 0)});
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      now += 4000;
      expect(totals(made.last), {'t': (7000, 0)});
      await leaveRoom(tester);
      await tester.pump(const Duration(minutes: 1));
    });

    testWidgets('opened again, the totals go on', (tester) async {
      await open(tester);
      now += 10000;
      await leaveRoom(tester);
      await tester.pump(const Duration(minutes: 1));
      expect(told(), {'t': (10000, 0)});
      now = 0;
      await open(tester);
      now += 5000;
      await leaveRoom(tester);
      await tester.pump(const Duration(minutes: 1));
      expect(told(), {'t': (15000, 0)});
    });

    testWidgets('an exam without the monitor has none of it', (tester) async {
      await open(tester, monitor: false);
      await tester.enterText(keyed('exam-text'), 'a');
      await tapKey(tester, 'exam-page-next');
      await leaveRoom(tester);
      await tester.pump(const Duration(minutes: 6));
      expect(made, isEmpty);
      expect(events, isEmpty);
    });
  });
}
