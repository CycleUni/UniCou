// The server's draft of a paper (docs/02-SDD.md 22.70) goes on on another device, and no device wipes what another wrote.
import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState, EditableText, TextSelection;
import 'package:flutter_riverpod/flutter_riverpod.dart' show ProviderScope;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unicou_app/core/auth/auth_state.dart';
import 'package:unicou_app/shared/forms/error_banner.dart';

import '../../helpers/fake_api.dart';
import 'exam_answer_test.dart' show draftOf, mine, receipt, studentApi, tapKey;
import 'exam_fixtures.dart';
import 'exam_room_test.dart' show draftPause, keyed, leaveRoom, openRoom, roomExam, roomItems, roomLive, teacherEnds;

const _draft = '/activities/q1/draft';
const _submit = '/activities/q1/submission';
const _myResponse = '/activities/q1/my-response';

int get _now => DateTime.now().millisecondsSinceEpoch;

/// The server as docs/02-SDD.md 22.70 has it: one draft; one that does not go on from it (`base`) is not stored and the
/// draft held comes back; a paper handed in `from_draft` is that draft.
class _Server {
  _Server({Map<String, Object?>? answers, this.seq = 0}) : answers = answers ?? {};

  Map<String, Object?> answers;
  int seq;
  bool readFails = false;
  bool replyLost = false;

  /// Nothing sent arrives: a page that is left sends what it has.
  bool putFails = false;
  Set<String> rejects = {};
  FakeResponse? refusal;
  Completer<void>? readGate;
  Completer<void>? putGate;
  Completer<void>? postGate;
  Map<String, Object?>? handedIn;
  int handedInAt = 0;
  bool revise = false;

  /// [handedIn] is the draft, taken without the student: another device's own answers may still go into it.
  bool drafted = false;
  final List<Map<String, dynamic>> bodies = [];
  final List<Map<String, dynamic>> posts = [];

  /// Another device saved [next].
  void other(Map<String, Object?> next, {int ahead = 5000}) {
    answers = next;
    seq = (seq > _now ? seq : _now) + ahead;
  }

  static Map<String, Object?> of(Map<String, dynamic> body) => {
    for (final a in body['answers'] as List) (a as Map)['item_id'] as String: a['answer'],
  };

  Map<String, Object?>? get _held => seq == 0
      ? null
      : {
          'answers': [
            for (final e in answers.entries) {'item_id': e.key, 'answer': e.value},
          ],
          'saved_at': seq,
          'seq': seq,
        };

  late final Routes routes = {
    'GET $_draft': (o) async {
      await readGate?.future;
      return readFails ? FakeResponse.error(503, 'common.errUnavailable') : json({'draft': _held});
    },
    'PUT $_draft': (o) async {
      if (putFails) return FakeResponse.error(503, 'common.errUnavailable');
      final b = bodyOf(o);
      bodies.add(b);
      final gate = putGate;
      if (b.containsKey('base') && seq != 0 && b['base'] != seq) {
        if (replyLost) return FakeResponse.error(503, 'common.errUnavailable');
        return json({'stale': true, 'seq': seq, 'saved_at': seq, 'saved': 0, 'rejected': <String>[], 'draft': _held});
      }
      seq = (b['seq'] as int) > seq ? b['seq'] as int : seq + 1;
      answers = of(b)..removeWhere((k, _) => rejects.contains(k));
      final stored = seq;
      await gate?.future;
      if (replyLost) return FakeResponse.error(503, 'common.errUnavailable');
      return json({'saved_at': _now, 'seq': stored, 'saved': answers.length, 'rejected': rejects.toList()});
    },
    'POST $_submit': (o) async {
      final b = bodyOf(o);
      posts.add(b);
      await postGate?.future;
      if (refusal case final r?) return r;
      final auto = b['from_draft'] == true;
      if (handedIn != null && (auto || (!revise && !drafted))) return FakeResponse.error(409, 'live.errAlreadyAnswered');
      final base = handedIn != null && drafted
          ? handedIn
          : seq != 0
          ? answers
          : null;
      final sent = of(b);
      final changed = b['changed'] as List?;
      drafted = auto && base != null;
      final merged = changed != null && base != null;
      final paper = handedIn = drafted
          ? base!
          : merged
          ? ({...base}
              ..removeWhere((k, _) => changed.contains(k))
              ..addAll({
                for (final k in changed)
                  if (sent.containsKey(k)) '$k': sent[k],
              }))
          : sent;
      handedInAt = _now;
      return json({
        ...receipt(),
        'accepted_at': handedInAt,
        'rev': posts.length,
        if (drafted) 'from_draft': true,
        if (merged) 'merged': true,
        'answers': [
          for (final k in paper.keys) {'item_id': k, 'response_id': 'r$k', 'rev': 1},
        ],
      });
    },
    'GET $_myResponse': (o) async => json(
      handedIn == null
          ? mine(const [])
          : mine([
              for (final e in handedIn!.entries) {'item_id': e.key, 'answer': e.value, 'rev': 1, 'submitted_at': handedInAt},
            ], submission: submissionJson(status: 'submitted', submittedAt: handedInAt)),
    ),
  };
}

Map<String, Object?> _text(String t) => {'text': t};
final Map<String, Object?> _seven = {'number': 7.0};
final Map<String, Object?> _optionA = {
  'options': [((roomItems[1]['options'] as List).first as Map)['id']],
};

/// What a device keeps: put away and taken out again to go from one to the other.
Future<Map<String, Object>> _device([Map<String, Object> next = const {}]) async {
  final prefs = await SharedPreferences.getInstance();
  final old = {for (final k in prefs.getKeys()) k: prefs.get(k)!};
  SharedPreferences.setMockInitialValues(next);
  return old;
}

Future<void> _some(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pump(const Duration(milliseconds: 500));
}

/// The draft's next regular turn.
Future<void> _upload(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 60));
  await _some(tester);
}

Future<void> _until(WidgetTester tester, int at) async {
  await tester.runAsync(() => Future<void>.delayed(Duration(milliseconds: (at - _now).clamp(0, 60000) + 150)));
  await tester.pump(const Duration(seconds: 1));
  await _some(tester);
}

/// The end is set only when the test gets there: opening and typing can take long on a busy machine.
Future<void> _timeRunsOut(WidgetTester tester, FakeApi api) async {
  final endsAt = _now + 300;
  api.live.last.push('activity.updated', seq: 50, data: {'activity_id': 'q1', 'run_no': 1, 'ends_at': endsAt});
  await tester.pump();
  await _until(tester, endsAt);
}

void _resume(WidgetTester tester) {
  for (final s in [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(s);
  }
}

Finder get _number => keyed('item2-exam-number');

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('nothing here: the answers of the other device show, on page 1 and without marks, and a press hands them in', (tester) async {
    final server = _Server(answers: {'i4': _text('手機寫的'), 'i1': _optionA}, seq: _now - 60000);
    final api = await studentApi(server.routes, exam: roomExam(pageSize: null));
    await openRoom(tester, api);
    expect(find.text('手機寫的'), findsOneWidget);
    expect(keyed('exam-draft-restored'), findsOneWidget);
    await _upload(tester);
    expect(server.bodies, isEmpty, reason: 'the server has it');
    await tapKey(tester, 'exam-submit');
    expect(find.text('已作答 2 / 5 題'), findsOneWidget);
    await tapKey(tester, 'exam-hand-in');
    expect(_Server.of(server.posts.single), {'i4': _text('手機寫的'), 'i1': _optionA});
    await leaveRoom(tester);
  });

  testWidgets('leaving the page right after typing: the last answer still reaches the server', (tester) async {
    final server = _Server();
    final api = await studentApi(server.routes, exam: roomExam(pageSize: null));
    await openRoom(tester, api);
    await tester.enterText(keyed('exam-text'), '最後一句');
    GoRouter.of(tester.element(keyed('exam-text'))).go('/courses/c1');
    await tester.pump();
    await _some(tester);
    expect(server.answers, {'i4': _text('最後一句')});
  });

  testWidgets('the page goes because the account signed out: nothing is sent', (tester) async {
    final server = _Server();
    final api = await studentApi(server.routes, exam: roomExam(pageSize: null));
    await openRoom(tester, api);
    await tester.enterText(keyed('exam-text'), '沒送出的');
    ProviderScope.containerOf(tester.element(keyed('exam-text'))).read(authStateProvider.notifier).set(const SignedOut());
    await _some(tester);
    expect(keyed('exam-text'), findsNothing);
    expect(server.bodies, isEmpty);
  });

  testWidgets('slow: the paper opens after 2 s; what is written before it arrives stays, the rest is filled, nothing is sent until then', (
    tester,
  ) async {
    final server = _Server(answers: {'i4': _text('手機寫的'), 'i5': _seven, 'i1': _optionA}, seq: _now + 3600000)..readGate = Completer<void>();
    final api = await studentApi(server.routes, exam: roomExam(pageSize: null));
    await openRoom(tester, api, settle: false);
    await tester.pump(const Duration(seconds: 2));
    expect(server.readGate!.isCompleted, isFalse);
    await tester.enterText(keyed('exam-text'), '這裡寫的');
    // Written and taken away again, without ever seeing the 7: nothing here takes that away.
    await tester.enterText(keyed('item2-exam-number'), '3');
    await tester.enterText(keyed('item2-exam-number'), '');
    await _upload(tester);
    expect(server.bodies, isEmpty);
    expect((await draftOf('q1'))!['answers'], {'i4': _text('這裡寫的')}, reason: 'kept on this device meanwhile');
    server.readGate!.complete();
    await _some(tester);
    expect(find.text('這裡寫的'), findsOneWidget);
    expect(find.text('手機寫的'), findsNothing);
    expect(keyed('exam-draft-restored'), findsOneWidget);
    await _upload(tester);
    // Also when the other device's clock is ahead.
    expect(server.answers, {'i4': _text('這裡寫的'), 'i1': _optionA, 'i5': _seven});
    await leaveRoom(tester);
  });

  testWidgets('one device after the other and back again: each goes on where the other stopped', (tester) async {
    final server = _Server();
    final api = await studentApi(server.routes, exam: roomExam(pageSize: null));
    await openRoom(tester, api);
    await tester.enterText(keyed('exam-text'), '手機一');
    await _upload(tester);
    expect(server.answers, {'i4': _text('手機一')});
    await leaveRoom(tester);

    final phone = await _device();
    await openRoom(tester, api);
    expect(find.text('手機一'), findsOneWidget);
    await tester.enterText(keyed('exam-text'), '電腦二');
    await tester.enterText(keyed('item2-exam-number'), '7');
    await _upload(tester);
    await leaveRoom(tester);

    final computer = await _device(phone);
    await openRoom(tester, api);
    expect(find.text('電腦二'), findsOneWidget);
    expect(find.text('7'), findsOneWidget);
    expect(find.text('手機一'), findsNothing);
    await tester.enterText(keyed('exam-text'), '手機三');
    await _upload(tester);
    await leaveRoom(tester);

    await _device(computer);
    await openRoom(tester, api);
    expect(find.text('手機三'), findsOneWidget);
    expect(find.text('7'), findsOneWidget);
    await leaveRoom(tester);
  });

  for (final before in [false, true]) {
    testWidgets(
      'something here never reached the server (an earlier version did: $before): it stays, only the questions without an answer are filled',
      (tester) async {
        final server = _Server();
        final api = await studentApi(server.routes, exam: roomExam(pageSize: null));
        await openRoom(tester, api);
        if (before) {
          await tester.enterText(keyed('exam-text'), '早一點');
          await _upload(tester);
          expect(server.bodies, hasLength(1));
        }
        await tester.enterText(keyed('exam-text'), '沒送出');
        await draftPause(tester);
        await leaveRoom(tester);
        server
          ..answers = {'i4': _text('電腦'), 'i1': _optionA}
          ..seq = _now + 1000;
        await openRoom(tester, api);
        expect(find.text('沒送出'), findsOneWidget);
        expect(find.text('電腦'), findsNothing);
        await _upload(tester);
        expect(server.answers, {'i4': _text('沒送出'), 'i1': _optionA});
        await leaveRoom(tester);
      },
    );
  }

  testWidgets('the App back in front with the page still open: what the other device wrote since shows', (tester) async {
    final server = _Server();
    final api = await studentApi(server.routes, exam: roomExam(pageSize: null));
    await openRoom(tester, api);
    await tester.enterText(keyed('exam-text'), '手機');
    await _upload(tester);
    server
      ..answers = {'i4': _text('電腦')}
      ..seq = _now + 5000;
    _resume(tester);
    await _some(tester);
    expect(find.text('電腦'), findsOneWidget);
    expect(find.text('手機'), findsNothing);
    await leaveRoom(tester);
  });

  testWidgets('the read keeps failing: the paper opens, nothing is sent, it is tried every 24 s', (tester) async {
    final server = _Server(answers: {'i1': _optionA}, seq: _now - 1000)..readFails = true;
    final api = await studentApi(server.routes, exam: roomExam(pageSize: null));
    await openRoom(tester, api);
    await tester.enterText(keyed('exam-text'), '答');
    final before = api.calls('GET', _draft).length;
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(seconds: 24));
    }
    await tester.pump();
    expect(server.bodies, isEmpty);
    expect(api.calls('GET', _draft).length - before, inInclusiveRange(2, 3));
    expect((await draftOf('q1'))!['answers'], {'i4': _text('答')});
    server.readFails = false;
    await _upload(tester);
    await _upload(tester);
    expect(server.answers, {'i4': _text('答'), 'i1': _optionA});
    await leaveRoom(tester);
  });

  testWidgets('what no longer fits the paper is left out; a picture shows and is handed in', (tester) async {
    final server = _Server(
      answers: {
        'gone': _text('x'),
        'i4': _text('答'),
        'i1': {
          'options': ['no-such-option'],
        },
        'i5': _text('not a number'),
        'i3': {'file_id': 'f9', 'note': '圖說'},
      },
      seq: _now - 1000,
    );
    final api = await studentApi(server.routes, exam: roomExam(pageSize: null));
    await openRoom(tester, api);
    expect(keyed('item4-exam-image-remove'), findsOneWidget);
    expect(find.text('圖說'), findsOneWidget);
    await tapKey(tester, 'exam-submit');
    await tapKey(tester, 'exam-hand-in');
    expect(_Server.of(server.posts.single), {
      'i4': _text('答'),
      'i3': {'file_id': 'f9', 'note': '圖說'},
    });
    await leaveRoom(tester);
  });

  testWidgets('handed in: the draft is not asked for', (tester) async {
    final server = _Server(answers: {'i4': _text('草稿')}, seq: _now - 1000)..handedIn = {'i4': _text('交出的')};
    final api = await studentApi(server.routes, exam: roomExam(pageSize: null, allowRevise: true));
    await openRoom(tester, api, live: roomLive(allowRevise: true));
    expect(find.text('交出的'), findsOneWidget);
    expect(api.calls('GET', _draft), isEmpty);
    await leaveRoom(tester);
  });

  testWidgets('a new run: the draft read for the old one is dropped, and it is asked again before anything is sent', (tester) async {
    final server = _Server(answers: {'i4': _text('舊的')}, seq: _now - 1000);
    var run = 1;
    final api = await studentApi({
      ...server.routes,
      'GET /activities/q1': (o) async => json(roomExam(pageSize: null, runNo: run)),
      'GET $_myResponse': (o) async => json({...mine(const []), 'run_no': run}),
    });
    await openRoom(tester, api);
    expect(find.text('舊的'), findsOneWidget);
    run = 2;
    server
      ..answers = {}
      ..seq = 0;
    final reads = api.calls('GET', _draft).length;
    api.live.last.push('activity.reset', seq: 8, data: {'activity_id': 'q1', 'run_no': 2});
    await _some(tester);
    expect(find.text('舊的'), findsNothing);
    expect(api.calls('GET', _draft).length, greaterThan(reads));
    await _upload(tester);
    expect(server.bodies, isEmpty);
    await leaveRoom(tester);
  });

  testWidgets('the teacher ends the exam: a page with restored answers only sends nothing', (tester) async {
    final server = _Server(answers: {'i4': _text('手機')}, seq: _now - 1000);
    final api = await studentApi(server.routes, exam: roomExam(pageSize: null));
    await openRoom(tester, api);
    expect(find.text('手機'), findsOneWidget);
    teacherEnds(api);
    await _some(tester);
    expect(server.posts, isEmpty);
    await leaveRoom(tester);
  });

  for (final wrote in [false, true]) {
    testWidgets(
      'both open at the end of the time: ${wrote ? 'what was written here is handed in' : 'restored only, the newer '
                'answers on the server count and show'}',
      (tester) async {
        final endsAt = _now + 3000;
        final server = _Server(answers: {'i4': _text('手機舊')}, seq: _now - 1000);
        final api = await studentApi(server.routes, exam: roomExam(pageSize: null, endsAt: endsAt));
        await openRoom(tester, api, live: roomLive(endsAt: endsAt));
        expect(find.text('手機舊'), findsOneWidget);
        if (wrote) await tester.enterText(keyed('exam-text'), '這裡');
        server
          ..answers = {'i4': _text('手機新')}
          ..seq = _now + 1000;
        await _until(tester, endsAt);
        expect(server.posts, hasLength(1));
        expect(server.handedIn, {'i4': _text(wrote ? '這裡' : '手機新')});
        expect(find.text(wrote ? '這裡' : '手機新'), findsOneWidget);
        expect(keyed('submitted-receipt'), findsOneWidget);
        await leaveRoom(tester);
      },
    );
  }
  testWidgets('restored on this device but never sent: the end of the time hands it in', (tester) async {
    final server = _Server();
    final api = await studentApi(server.routes, exam: roomExam(pageSize: null));
    await openRoom(tester, api);
    await tester.enterText(keyed('exam-text'), '沒送出');
    await draftPause(tester);
    await leaveRoom(tester);
    final endsAt = _now + 600000;
    server
      ..answers = {'i4': _text('電腦')}
      ..seq = _now;
    final again = await studentApi(server.routes, exam: roomExam(pageSize: null, endsAt: endsAt));
    await openRoom(tester, again, live: roomLive(endsAt: endsAt));
    await _timeRunsOut(tester, again);
    expect(server.handedIn, {'i4': _text('沒送出')});
    await leaveRoom(tester);
  });

  group('two devices on one paper, question by question', () {
    for (final ahead in [-1, 300000]) {
      testWidgets('this page stayed open: what the other one wrote is not overwritten (its clock: $ahead ms)', (tester) async {
        final server = _Server();
        final api = await studentApi(server.routes, exam: roomExam(pageSize: null));
        await openRoom(tester, api);
        await tester.enterText(keyed('exam-text'), '這台一');
        await _upload(tester);
        final mineSeq = server.seq;
        server
          ..answers = {'i4': _text('另一台'), 'i1': _optionA}
          ..seq = mineSeq + (ahead < 0 ? 1 : ahead);
        await tester.enterText(_number, '7');
        await _upload(tester);
        await _upload(tester);
        final all = {'i4': _text('另一台'), 'i1': _optionA, 'i5': _seven};
        expect(server.answers, all);
        expect(find.text('另一台'), findsOneWidget);
        expect(server.bodies.last['base'], isNot(server.bodies[1]['base']));
        expect(server.bodies.last['run_no'], 1);
        final n = server.bodies.length;
        await _upload(tester);
        expect(server.bodies, hasLength(n));
        await leaveRoom(tester);
      });
    }

    testWidgets('changed on both: this one stays; emptied there and untouched here: empty', (tester) async {
      final server = _Server(answers: {'i4': _text('原'), 'i5': _seven, 'i1': _optionA}, seq: _now - 60000);
      final api = await studentApi(server.routes, exam: roomExam(pageSize: null));
      await openRoom(tester, api);
      await tester.enterText(keyed('exam-text'), '這台');
      server.other({'i4': _text('那台'), 'i1': _optionA});
      await _upload(tester);
      await _upload(tester);
      expect(server.answers, {'i4': _text('這台'), 'i1': _optionA});
      expect(tester.widget<EditableText>(find.descendant(of: _number, matching: find.byType(EditableText))).controller.text, '');
      await leaveRoom(tester);
    });

    testWidgets('typed before the read on coming back arrives: only that question is this one\'s, and the cursor stays', (tester) async {
      final server = _Server();
      final api = await studentApi(server.routes, exam: roomExam(pageSize: null));
      await openRoom(tester, api);
      await tester.enterText(keyed('exam-text'), '這台舊');
      await _upload(tester);
      server
        ..other({'i4': _text('那台新')})
        ..readGate = Completer<void>();
      _resume(tester);
      await tester.pump();
      await tester.enterText(_number, '71');
      final field = tester.widget<EditableText>(find.descendant(of: _number, matching: find.byType(EditableText))).controller
        ..selection = const TextSelection.collapsed(offset: 1);
      server.readGate!.complete();
      await _some(tester);
      expect(field.text, '71');
      expect(field.selection.baseOffset, 1);
      expect(find.text('那台新'), findsOneWidget);
      await _upload(tester);
      expect(server.answers, {
        'i4': _text('那台新'),
        'i5': {'number': 71.0},
      });
      await leaveRoom(tester);
    });

    testWidgets('back in front within 10 s of a read: it is made when they end', (tester) async {
      final server = _Server(answers: {'i4': _text('舊')}, seq: _now - 60000);
      final api = await studentApi(server.routes, exam: roomExam(pageSize: null));
      await openRoom(tester, api);
      server.other({'i4': _text('新')});
      _resume(tester);
      await _some(tester);
      expect(find.text('新'), findsNothing);
      await tester.pump(const Duration(seconds: 10));
      await _some(tester);
      expect(find.text('新'), findsOneWidget);
      final reads = api.calls('GET', _draft).length;
      await tester.pump(const Duration(seconds: 60));
      expect(api.calls('GET', _draft).length, reads);
      await leaveRoom(tester);
    });

    testWidgets('an upload whose answer got lost, the App killed, the other device went on from it: that one stays', (tester) async {
      final server = _Server()..replyLost = true;
      final api = await studentApi(server.routes, exam: roomExam(pageSize: null));
      await openRoom(tester, api);
      await tester.enterText(keyed('exam-text'), '這台舊');
      await _upload(tester);
      await leaveRoom(tester);
      server
        ..replyLost = false
        ..other({'i4': _text('那台新')});
      await openRoom(tester, api);
      expect(find.text('那台新'), findsOneWidget);
      await _upload(tester);
      expect(server.answers, {'i4': _text('那台新')});
      await leaveRoom(tester);
    });

    testWidgets('that upload lost, then changed again here: the change stays', (tester) async {
      final server = _Server()..replyLost = true;
      final api = await studentApi(server.routes, exam: roomExam(pageSize: null));
      await openRoom(tester, api);
      await tester.enterText(keyed('exam-text'), '這台舊');
      await _upload(tester);
      server.replyLost = false;
      await tester.enterText(keyed('exam-text'), '這台再改');
      await draftPause(tester);
      await leaveRoom(tester);
      await openRoom(tester, api);
      expect(find.text('這台再改'), findsOneWidget);
      await _upload(tester);
      expect(server.answers, {'i4': _text('這台再改')});
      await leaveRoom(tester);
    });

    testWidgets('a read begun before my last upload brings nothing older back', (tester) async {
      final server = _Server();
      Completer<void>? gate;
      final api = await studentApi({
        ...server.routes,
        'GET $_draft': (o) async {
          final then = server._held;
          await gate?.future;
          return json({'draft': then});
        },
      }, exam: roomExam(pageSize: null));
      await openRoom(tester, api);
      await tester.enterText(keyed('exam-text'), 'A');
      await _upload(tester);
      gate = Completer<void>();
      _resume(tester);
      await tester.pump();
      await tester.enterText(keyed('exam-text'), 'B');
      await _upload(tester);
      expect(server.answers, {'i4': _text('B')});
      gate.complete();
      await _some(tester);
      expect(find.text('B'), findsOneWidget);
      await leaveRoom(tester);
    });

    testWidgets('"Other" picked here and not written yet: an answer from the other device does not take it away', (tester) async {
      final server = _Server();
      final api = await studentApi(
        server.routes,
        exam: {
          ...roomExam(pageSize: null),
          'items': [
            for (final i in roomItems) i['id'] == 'i1' ? {...i, 'allow_other': true} : i,
          ],
        },
      );
      await openRoom(tester, api);
      await tapKey(tester, 'item1-exam-option-other');
      await tester.pump(const Duration(seconds: 11));
      server.other({'i1': _optionA});
      _resume(tester);
      await _some(tester);
      expect(keyed('item1-exam-answer-other'), findsOneWidget);
      await leaveRoom(tester);
    });

    group('sent without word, then changed back here', () {
      Future<(FakeApi, _Server)> lost(WidgetTester tester, List<String> texts, {required String back, bool arrives = true}) async {
        final server = _Server();
        final api = await studentApi(server.routes, exam: roomExam(pageSize: null));
        await openRoom(tester, api);
        await tester.enterText(keyed('exam-text'), 'A');
        await _upload(tester);
        final before = (server.answers, server.seq);
        server.replyLost = true;
        for (final (n, x) in texts.indexed) {
          await tester.enterText(keyed('exam-text'), x);
          await _upload(tester);
          // Only the first of them arrived: what follows does not go on from it.
          if (n == 0) expect(server.answers['i4'], x.isEmpty ? isNull : _text(x));
          await tester.pump(const Duration(seconds: 48));
        }
        if (!arrives) {
          server
            ..answers = before.$1
            ..seq = before.$2;
        }
        server.replyLost = false;
        await tester.enterText(keyed('exam-text'), back);
        await draftPause(tester);
        return (api, server);
      }

      for (final (name, sent, back) in [
        ('B', ['B'], 'A'),
        ('B, C', ['B', 'C'], 'A'),
        ('B, C, back to B', ['B', 'C', 'B'], 'C'),
        ('emptied', [''], 'A'),
        ('B, then emptied', ['B'], ''),
      ]) {
        for (final restart in [false, true]) {
          testWidgets('$name, now "$back": it stays and is sent${restart ? ', after a restart too' : ''}', (tester) async {
            final (api, server) = await lost(tester, sent, back: back);
            if (restart) {
              await leaveRoom(tester);
              await openRoom(tester, api);
            }
            _resume(tester);
            await _some(tester);
            for (var i = 0; i < 3; i++) {
              await _upload(tester);
            }
            expect(server.answers, back.isEmpty ? isEmpty : {'i4': _text(back)});
            if (back.isNotEmpty) expect(find.text(back), findsOneWidget);
            await leaveRoom(tester);
          });
        }
      }

      testWidgets('the time runs out before anything else is sent: what is here is handed in', (tester) async {
        final (api, server) = await lost(tester, ['B'], back: 'A');
        await _timeRunsOut(tester, api);
        expect(server.posts.single.containsKey('from_draft'), isFalse);
        expect(server.handedIn, {'i4': _text('A')});
        await leaveRoom(tester);
      });

      testWidgets('restarted, the draft cannot be read, the time runs out: what is here is handed in', (tester) async {
        final (api, server) = await lost(tester, ['B'], back: 'A');
        await leaveRoom(tester);
        server.readFails = true;
        await openRoom(tester, api);
        await _timeRunsOut(tester, api);
        expect(server.handedIn, {'i4': _text('A')});
        await leaveRoom(tester);
      });

      testWidgets('nothing known at the server, sent without word, emptied, restarted: it stays empty', (tester) async {
        final server = _Server()..replyLost = true;
        final api = await studentApi(server.routes, exam: roomExam(pageSize: null));
        await openRoom(tester, api);
        await tester.enterText(keyed('exam-text'), 'B');
        await _upload(tester);
        server.replyLost = false;
        await tester.enterText(keyed('exam-text'), '');
        await draftPause(tester);
        await leaveRoom(tester);
        await openRoom(tester, api);
        expect(find.text('B'), findsNothing);
        await _upload(tester);
        await _upload(tester);
        expect(server.answers, isEmpty);
        await leaveRoom(tester);
      });

      testWidgets('B arrived, C did not, the other device went on from B with another question: C stays', (tester) async {
        final (_, server) = await lost(tester, ['B', 'C'], back: 'C');
        server.other({'i4': _text('B'), 'i1': _optionA});
        // The pauses after the failures, then a turn that brings the other one's draft, then one that takes this one's.
        for (var i = 0; i < 4; i++) {
          await _upload(tester);
        }
        expect(server.answers, {'i4': _text('C'), 'i1': _optionA});
        await leaveRoom(tester);
      });

      testWidgets('nothing known at the server, sent and then emptied, both without word: it stays empty', (tester) async {
        final server = _Server()..replyLost = true;
        final api = await studentApi(server.routes, exam: roomExam(pageSize: null));
        await openRoom(tester, api);
        await tester.enterText(keyed('exam-text'), 'B');
        await _upload(tester);
        await tester.enterText(keyed('exam-text'), '');
        await _upload(tester);
        await tester.pump(const Duration(seconds: 48));
        expect(server.answers, {'i4': _text('B')});
        server.replyLost = false;
        _resume(tester);
        await _some(tester);
        expect(find.text('B'), findsNothing);
        await _upload(tester);
        await _upload(tester);
        expect(server.answers, isEmpty);
        await leaveRoom(tester);
      });

      testWidgets('it never arrived: sent once more, then quiet', (tester) async {
        final (_, server) = await lost(tester, ['B'], back: 'A', arrives: false);
        await _upload(tester);
        final n = server.bodies.length;
        await _upload(tester);
        await _upload(tester);
        expect(server.bodies, hasLength(n));
        expect(server.answers, {'i4': _text('A')});
        await leaveRoom(tester);
      });

      testWidgets('the other device saved before that was sent, so it had not seen it: what is here stays', (tester) async {
        final server = _Server();
        final api = await studentApi(server.routes, exam: roomExam(pageSize: null));
        await openRoom(tester, api);
        await tester.enterText(keyed('exam-text'), 'A');
        await _upload(tester);
        server
          ..answers = {'i4': _text('D')}
          ..seq += 1
          ..replyLost = true;
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.enterText(keyed('exam-text'), 'C');
        await _upload(tester);
        server.replyLost = false;
        _resume(tester);
        await _some(tester);
        for (var i = 0; i < 3; i++) {
          await _upload(tester);
        }
        expect(server.answers, {'i4': _text('C')});
        await leaveRoom(tester);
      });

      testWidgets('sent back to A without word too, and the other device changed it later: that one wins', (tester) async {
        final (api, server) = await lost(tester, ['B', 'A'], back: 'A');
        server.other({'i4': _text('D')});
        _resume(tester);
        await _some(tester);
        await tester.pump(const Duration(seconds: 10));
        await _some(tester);
        expect(find.text('D'), findsOneWidget);
        await _upload(tester);
        expect(server.answers, {'i4': _text('D')});
        expect(api.calls('PUT', _draft), isNotEmpty);
        await leaveRoom(tester);
      });
    });

    testWidgets('emptied on purpose: it does not come back after a reload, and is emptied on the server', (tester) async {
      final server = _Server();
      final api = await studentApi(server.routes, exam: roomExam(pageSize: null));
      await openRoom(tester, api);
      await tester.enterText(keyed('exam-text'), '留著');
      await tester.enterText(_number, '7');
      await _upload(tester);
      await tester.enterText(_number, '');
      await draftPause(tester);
      await leaveRoom(tester);
      await openRoom(tester, api);
      expect(find.text('7'), findsNothing);
      await _upload(tester);
      expect(server.answers, {'i4': _text('留著')});
      // The last answer too.
      await tester.enterText(keyed('exam-text'), '');
      await draftPause(tester);
      await leaveRoom(tester);
      await openRoom(tester, api);
      expect(find.text('留著'), findsNothing);
      await _upload(tester);
      expect(server.answers, isEmpty);
      await leaveRoom(tester);
    });

    testWidgets('kept here as the server has it: nothing goes out after a reload, and the next change goes on from it', (tester) async {
      final server = _Server();
      final api = await studentApi(server.routes, exam: roomExam(pageSize: null));
      await openRoom(tester, api);
      await tester.enterText(keyed('exam-text'), '答');
      await _upload(tester);
      await leaveRoom(tester);
      server.readFails = true;
      await openRoom(tester, api);
      server.readFails = false;
      await _upload(tester);
      await _upload(tester);
      expect(server.bodies, hasLength(1));
      final held = server.seq;
      await tester.enterText(_number, '7');
      await _upload(tester);
      expect(server.bodies.last['base'], held);
      await leaveRoom(tester);
    });

    testWidgets('the server says the paper is of an earlier run: not asked again until something changes', (tester) async {
      final server = _Server();
      final api = await studentApi({
        ...server.routes,
        'PUT $_draft': (o) async {
          server.bodies.add(bodyOf(o));
          return FakeResponse.error(409, 'exam.errStaleRun');
        },
      }, exam: roomExam(pageSize: null));
      await openRoom(tester, api);
      await tester.enterText(keyed('exam-text'), '答');
      for (var i = 0; i < 4; i++) {
        await _upload(tester);
      }
      expect(server.bodies, hasLength(1));
      await leaveRoom(tester);
    });

    testWidgets('always another draft at the server: not sent for ever', (tester) async {
      final server = _Server();
      final api = await studentApi({
        ...server.routes,
        'PUT $_draft': (o) async {
          server.bodies.add(bodyOf(o));
          server.other({'i1': _optionA}, ahead: 1);
          return json({'stale': true, 'seq': server.seq, 'saved_at': 1, 'rejected': <String>[], 'draft': server._held});
        },
      }, exam: roomExam(pageSize: null));
      await openRoom(tester, api);
      await tester.enterText(keyed('exam-text'), '答');
      for (var i = 0; i < 15; i++) {
        await _upload(tester);
      }
      expect(server.bodies.length, inInclusiveRange(3, 8));
      expect(find.text('答'), findsOneWidget);
      await leaveRoom(tester);
    });

    testWidgets('no connection when the paper opened: the read is made as soon as there is one', (tester) async {
      final server = _Server(answers: {'i4': _text('那台')}, seq: _now - 1000)..readFails = true;
      final api = await studentApi(server.routes, exam: roomExam(pageSize: null));
      await openRoom(tester, api);
      api.connectivity.add([ConnectivityResult.none]);
      await tester.pump(const Duration(seconds: 11));
      server.readFails = false;
      api.connectivity.add([ConnectivityResult.wifi]);
      await _some(tester);
      expect(find.text('那台'), findsOneWidget);
      await leaveRoom(tester);
    });

    testWidgets('an upload for the old run answered after the new one began says nothing about the new one', (tester) async {
      final server = _Server()..putGate = Completer<void>();
      var run = 1;
      final api = await studentApi({
        ...server.routes,
        'GET /activities/q1': (o) async => json(roomExam(pageSize: null, runNo: run)),
        'GET $_myResponse': (o) async => json({...mine(const []), 'run_no': run}),
      });
      // Opened live first: the page is built once more when the live channel connects.
      await openRoom(tester, api);
      await tester.enterText(keyed('exam-text'), '舊');
      await tester.pump(const Duration(seconds: 60));
      expect(server.bodies, hasLength(1));
      run = 2;
      server
        ..answers = {}
        ..seq = 0;
      api.live.last.push('activity.reset', seq: 8, data: {'activity_id': 'q1', 'run_no': 2});
      await _some(tester);
      final gate = server.putGate!;
      server.putGate = null;
      gate.complete();
      await _some(tester);
      await tester.enterText(keyed('exam-text'), '新');
      await _upload(tester);
      expect(server.bodies.last['base'], isNull);
      expect(server.bodies.last['run_no'], 2);
      expect(server.answers, {'i4': _text('新')});
      await leaveRoom(tester);
    });
  });

  group('the end', () {
    for (final how in ['time', 'teacher']) {
      testWidgets('written here, all uploaded, then the other device went on ($how): its paper counts', (tester) async {
        final endsAt = _now + 600000;
        final server = _Server();
        final api = await studentApi(server.routes, exam: roomExam(pageSize: null, endsAt: endsAt));
        await openRoom(tester, api, live: roomLive(endsAt: endsAt));
        await tester.enterText(keyed('exam-text'), '這台舊');
        await _upload(tester);
        server.other({'i4': _text('那台新'), 'i1': _optionA});
        if (how == 'teacher') {
          teacherEnds(api);
          await _some(tester);
        } else {
          await _timeRunsOut(tester, api);
        }
        expect(server.posts.single['from_draft'], isTrue);
        expect(_Server.of(server.posts.single), {'i4': _text('這台舊')}, reason: 'should the server have no draft');
        expect(server.handedIn, {'i4': _text('那台新'), 'i1': _optionA});
        expect(find.text('那台新'), findsOneWidget);
        await leaveRoom(tester);
      });
    }

    for (final how in ['time', 'teacher']) {
      for (final order in ['before', 'after']) {
        testWidgets('unsent text here, other questions changed on the other device, which hands in $order this one ($how): both are in', (
          tester,
        ) async {
          final endsAt = _now + 600000;
          final server = _Server(answers: {'i4': _text('原'), 'i5': _seven}, seq: _now - 60000);
          final api = await studentApi(server.routes, exam: roomExam(pageSize: null, endsAt: endsAt));
          await openRoom(tester, api, live: roomLive(endsAt: endsAt));
          await tester.enterText(keyed('exam-text'), '這台');
          // One question emptied there, one added.
          server.other({'i4': _text('原'), 'i1': _optionA});
          if (order == 'before') {
            server
              ..handedIn = server.answers
              ..drafted = true
              ..handedInAt = _now;
          }
          if (how == 'teacher') {
            teacherEnds(api);
            await _some(tester);
          } else {
            await _timeRunsOut(tester, api);
          }
          expect(server.posts.single['changed'], ['i4']);
          expect(_Server.of(server.posts.single), {'i4': _text('這台'), 'i5': _seven}, reason: 'the whole page goes along');
          final both = {'i4': _text('這台'), 'i1': _optionA};
          expect(server.handedIn, both);
          // The other device's own hand-in changes nothing any more.
          final late = await (server.routes['POST $_submit']!)(
            RequestOptions(path: _submit, data: {'answers': <Object>[], 'from_draft': true}),
          );
          expect(late.status, 409);
          expect(server.handedIn, both);
          expect(find.text('這台'), findsOneWidget);
          expect(find.text('7'), findsNothing, reason: 'the paper as the server has it');
          await leaveRoom(tester);
        });
      }
    }

    testWidgets('emptied here and unsent: named as changed, so the server does not keep it', (tester) async {
      final server = _Server(answers: {'i4': _text('原'), 'i5': _seven}, seq: _now - 60000);
      final api = await studentApi(server.routes, exam: roomExam(pageSize: null));
      await openRoom(tester, api);
      await tester.enterText(_number, '');
      await _timeRunsOut(tester, api);
      expect(server.posts.single['changed'], ['i5']);
      expect(server.handedIn, {'i4': _text('原')});
      await leaveRoom(tester);
    });

    testWidgets('no connection at the end: what waits says what was changed here, each time and after a restart', (tester) async {
      final server = _Server(answers: {'i4': _text('原')}, seq: _now - 60000)..refusal = FakeResponse.error(503, 'common.errUnavailable');
      int? end;
      final api = await studentApi({...server.routes, 'GET /activities/q1': (o) async => json(roomExam(pageSize: null, endsAt: end))});
      await openRoom(tester, api);
      await tester.enterText(keyed('exam-text'), '這台');
      server.other({'i4': _text('原'), 'i1': _optionA});
      end = _now + 300;
      await _timeRunsOut(tester, api);
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(seconds: 3));
      }
      expect(keyed('outbox-waiting'), findsOneWidget);
      await leaveRoom(tester);
      server
        ..refusal = null
        ..handedIn = server.answers
        ..drafted = true
        ..handedInAt = _now;
      final n = server.posts.length;
      await openRoom(tester, api);
      await _some(tester);
      expect(server.posts.length, n + 1);
      expect([for (final p in server.posts) p['changed']], everyElement(['i4']));
      final keys = {for (final c in api.calls('POST', _submit)) '${c.headers['Idempotency-Key']}'};
      expect(keys, hasLength(1));
      expect(server.handedIn, {'i4': _text('這台'), 'i1': _optionA});
      await leaveRoom(tester);
    });

    testWidgets('handed in there by the student meanwhile: the paper is that one, and the page says the last changes are not in it', (
      tester,
    ) async {
      final server = _Server(answers: {'i4': _text('原')}, seq: _now - 60000);
      final api = await studentApi(server.routes, exam: roomExam(pageSize: null));
      await openRoom(tester, api);
      await tester.enterText(keyed('exam-text'), '這台');
      server
        ..handedIn = {'i4': _text('那台按的')}
        ..handedInAt = _now;
      await _timeRunsOut(tester, api);
      await _some(tester);
      expect(server.handedIn, {'i4': _text('那台按的')});
      expect(find.text('那台按的'), findsOneWidget);
      expect(find.textContaining('未送達的修改不會計入'), findsOneWidget);
      expect(find.textContaining('伺服器未收到此考卷'), findsNothing);
      await leaveRoom(tester);
    });

    testWidgets('nothing unsent and handed in there already: no message at all, just the paper', (tester) async {
      final server = _Server(answers: {'i4': _text('原')}, seq: _now - 60000);
      final api = await studentApi(server.routes, exam: roomExam(pageSize: null));
      await openRoom(tester, api);
      server
        ..handedIn = {'i4': _text('那台按的')}
        ..handedInAt = _now;
      await _timeRunsOut(tester, api);
      await _some(tester);
      expect(find.text('那台按的'), findsOneWidget);
      expect(keyed('submitted-receipt'), findsOneWidget);
      expect(keyed('outbox-refused'), findsNothing);
      expect(find.byType(ErrorBanner).evaluate().where((e) => (e.widget as ErrorBanner).error != null), isEmpty);
      await leaveRoom(tester);
    });

    testWidgets('back online: what waited goes out at once, not after the longer and longer pauses', (tester) async {
      final server = _Server()..replyLost = true;
      final api = await studentApi({
        ...server.routes,
        'PUT $_draft': (o) async =>
            server.replyLost ? FakeResponse.error(503, 'common.errUnavailable') : await server.routes['PUT $_draft']!(o),
      }, exam: roomExam(pageSize: null, noEnd: true));
      await openRoom(tester, api, live: roomLive(noEnd: true));
      await tester.enterText(keyed('exam-text'), '這台');
      api.connectivity.add([ConnectivityResult.none]);
      await tester.pump(const Duration(seconds: 24 * 6 + 1));
      server.replyLost = false;
      api.connectivity.add([ConnectivityResult.wifi]);
      await tester.pump(const Duration(seconds: 6));
      expect(server.answers, {'i4': _text('這台')});
      // Coming and going all the time does not send all the time.
      final n = api.calls('PUT', _draft).length;
      for (var i = 0; i < 20; i++) {
        await tester.enterText(keyed('exam-text'), '這台$i');
        api.connectivity.add([ConnectivityResult.none]);
        await tester.pump(const Duration(milliseconds: 500));
        api.connectivity.add([ConnectivityResult.wifi]);
        await tester.pump(const Duration(milliseconds: 500));
      }
      expect(api.calls('PUT', _draft).length - n, inInclusiveRange(2, 6));
      await leaveRoom(tester);
    });

    testWidgets('back online before the draft was ever read: read, then sent at once', (tester) async {
      final server = _Server(answers: {'i1': _optionA}, seq: _now - 60000)..readFails = true;
      final api = await studentApi(server.routes, exam: roomExam(pageSize: null, noEnd: true));
      await openRoom(tester, api, live: roomLive(noEnd: true));
      await tester.enterText(keyed('exam-text'), '這台');
      api.connectivity.add([ConnectivityResult.none]);
      await tester.pump(const Duration(seconds: 11));
      server.readFails = false;
      api.connectivity.add([ConnectivityResult.wifi]);
      await _some(tester);
      expect(server.answers, {'i1': _optionA, 'i4': _text('這台')});
      await leaveRoom(tester);
    });

    testWidgets('shortly before the end what is unsent goes out, wherever the pauses between uploads are', (tester) async {
      final server = _Server();
      final api = await studentApi(server.routes, exam: roomExam(pageSize: null));
      await openRoom(tester, api);
      await tester.pump(const Duration(seconds: 25));
      // The end 15 s from now: before the next regular turn.
      api.live.last.push('activity.updated', seq: 50, data: {'activity_id': 'q1', 'run_no': 1, 'ends_at': _now + 15000});
      await tester.pump();
      await tester.enterText(keyed('exam-text'), '快結束');
      await tester.pump(const Duration(seconds: 2));
      expect(server.bodies, isEmpty);
      await tester.pump(const Duration(seconds: 6));
      expect(server.answers, {'i4': _text('快結束')});
      await tester.pump(const Duration(seconds: 6));
      expect(server.bodies, hasLength(1));
      await leaveRoom(tester);
    });

    for (final revise in [false, true]) {
      testWidgets('in the last seconds the other device hands in, nothing unsent: nothing goes out (older server revising: $revise)', (
        tester,
      ) async {
        final endsAt = _now + 600000;
        final server = _Server();
        final api = await studentApi(
          server.routes,
          exam: roomExam(pageSize: null, endsAt: endsAt, allowRevise: revise),
        );
        await openRoom(
          tester,
          api,
          live: roomLive(endsAt: endsAt, allowRevise: revise),
        );
        await tester.enterText(keyed('exam-text'), '這台');
        await _upload(tester);
        api.live.last.push('activity.updated', seq: 5, data: {'activity_id': 'q1', 'run_no': 1, 'ends_at': _now + 4000});
        await tester.pump();
        server
          ..handedIn = {'i4': _text('那台')}
          ..drafted = true
          ..handedInAt = _now;
        api.live.last.push('submission.accepted', seq: 6, data: {'activity_id': 'q1', 'run_no': 1, 'rev': 1});
        await _some(tester);
        expect(server.posts, isEmpty);
        await leaveRoom(tester);
      });
    }

    for (final read in [true, false]) {
      testWidgets('restored after a restart and never sent, the other device hands in in the last seconds, its draft '
          '${read ? 'read: what is here goes in' : 'never read: nothing is replaced'}', (tester) async {
        final endsAt = _now + 600000;
        final server = _Server(answers: {'i1': _optionA}, seq: _now - 60000);
        final api = await studentApi(server.routes, exam: roomExam(pageSize: null, endsAt: endsAt));
        await openRoom(tester, api, live: roomLive(endsAt: endsAt));
        await tester.enterText(keyed('exam-text'), '這台');
        await draftPause(tester);
        await leaveRoom(tester);
        server
          ..readFails = !read
          ..putFails = true;
        await openRoom(tester, api, live: roomLive(endsAt: endsAt));
        server.putFails = false;
        api.live.last.push('activity.updated', seq: 5, data: {'activity_id': 'q1', 'run_no': 1, 'ends_at': _now + 4000});
        await tester.pump();
        server
          ..handedIn = {'i1': _optionA}
          ..drafted = true
          ..handedInAt = _now;
        api.live.last.push('submission.accepted', seq: 6, data: {'activity_id': 'q1', 'run_no': 1, 'rev': 1});
        await _some(tester);
        expect(server.handedIn, {'i1': _optionA, if (read) 'i4': _text('這台')});
        await leaveRoom(tester);
      });
    }

    testWidgets('something the server refused to keep in the draft counts as missing there: the answers here are sent', (tester) async {
      final endsAt = _now + 600000;
      final server = _Server()..rejects = {'i5'};
      final api = await studentApi(server.routes, exam: roomExam(pageSize: null, endsAt: endsAt));
      await openRoom(tester, api, live: roomLive(endsAt: endsAt));
      await tester.enterText(keyed('exam-text'), '答');
      await tester.enterText(_number, '7');
      await _upload(tester);
      final sent = server.bodies.length;
      await _upload(tester);
      expect(server.bodies, hasLength(sent), reason: 'not again and again');
      await _timeRunsOut(tester, api);
      expect(server.posts.single.containsKey('from_draft'), isFalse);
      expect(server.handedIn, {'i4': _text('答'), 'i5': _seven});
      await leaveRoom(tester);
    });

    testWidgets('restored here and never sent: also when the teacher ends', (tester) async {
      final server = _Server();
      final api = await studentApi(server.routes, exam: roomExam(pageSize: null));
      await openRoom(tester, api);
      await tester.enterText(keyed('exam-text'), '只在這裡');
      await draftPause(tester);
      await leaveRoom(tester);
      server.putFails = true;
      await openRoom(tester, api);
      server.putFails = false;
      teacherEnds(api);
      await _some(tester);
      expect(server.handedIn, {'i4': _text('只在這裡')});
      await leaveRoom(tester);
    });

    testWidgets('but not without knowing the server\'s draft', (tester) async {
      final server = _Server();
      final api = await studentApi(server.routes, exam: roomExam(pageSize: null));
      await openRoom(tester, api);
      await tester.enterText(keyed('exam-text'), '只在這裡');
      await draftPause(tester);
      await leaveRoom(tester);
      server.readFails = true;
      await openRoom(tester, api);
      teacherEnds(api);
      await _some(tester);
      expect(server.posts, isEmpty);
      await leaveRoom(tester);
    });

    for (final late in [true, false]) {
      testWidgets('the other device hands in ${late ? 'in the last seconds' : 'well before the end'}, something here never sent: '
          '${late ? 'it still goes' : 'the paper is the other one'}', (tester) async {
        final endsAt = _now + 600000;
        final server = _Server();
        final api = await studentApi(server.routes, exam: roomExam(pageSize: null, endsAt: endsAt));
        await openRoom(tester, api, live: roomLive(endsAt: endsAt));
        await tester.enterText(keyed('exam-text'), '最後一句');
        if (late) {
          api.live.last.push('activity.updated', seq: 5, data: {'activity_id': 'q1', 'run_no': 1, 'ends_at': _now + 4000});
          await tester.pump();
        }
        server
          ..handedIn = {'i4': _text('那台草稿')}
          ..drafted = true
          ..handedInAt = _now;
        api.live.last.push('submission.accepted', seq: 6, data: {'activity_id': 'q1', 'run_no': 1, 'rev': 1});
        await _some(tester);
        expect(server.posts, hasLength(late ? 1 : 0));
        expect(find.text(late ? '最後一句' : '那台草稿'), findsOneWidget);
        await leaveRoom(tester);
      });
    }

    testWidgets('a press never leaves it to the server\'s draft', (tester) async {
      final endsAt = _now + 600000;
      final server = _Server(answers: {'i4': _text('草稿')}, seq: _now - 1000);
      final api = await studentApi(server.routes, exam: roomExam(pageSize: null, endsAt: endsAt));
      await openRoom(tester, api, live: roomLive(endsAt: endsAt));
      await tapKey(tester, 'exam-submit');
      await tapKey(tester, 'exam-hand-in');
      expect(server.posts.single.containsKey('from_draft'), isFalse);
      expect(server.posts.single['changed'], isNull);
      await leaveRoom(tester);
    });

    testWidgets('pressed and turned away, then the time runs out: from the draft, under another key', (tester) async {
      final server = _Server()..refusal = FakeResponse.error(403, 'common.errForbidden');
      final api = await studentApi(server.routes, exam: roomExam(pageSize: null));
      await openRoom(tester, api);
      await tester.enterText(keyed('exam-text'), '答');
      await _upload(tester);
      await tapKey(tester, 'exam-submit');
      await tapKey(tester, 'exam-hand-in');
      server.refusal = null;
      await _timeRunsOut(tester, api);
      expect([for (final p in server.posts) p['from_draft']], [null, true]);
      final keys = {for (final c in api.calls('POST', _submit)) '${c.headers['Idempotency-Key'] ?? c.headers['idempotency-key']}'};
      expect(keys, hasLength(2));
      expect(server.handedIn, {'i4': _text('答')});
      await leaveRoom(tester);
    });

    testWidgets('a draft read while the paper is on its way changes nothing on it, and is looked at when it is turned away', (
      tester,
    ) async {
      final server = _Server()
        ..postGate = Completer<void>()
        ..refusal = FakeResponse.error(429, 'common.errRateLimited');
      final api = await studentApi(server.routes, exam: roomExam(pageSize: null));
      await openRoom(tester, api);
      await tester.enterText(keyed('exam-text'), '這台');
      await tapKey(tester, 'exam-submit');
      await tester.pump(const Duration(seconds: 11));
      await tester.tap(keyed('exam-hand-in'));
      await tester.pump(const Duration(milliseconds: 50));
      server.other({'i4': _text('這台'), 'i1': _optionA});
      _resume(tester);
      await _some(tester);
      expect(find.text('已作答 1 / 5 題'), findsOneWidget);
      server.postGate!.complete();
      await _some(tester);
      expect(find.text('已作答 2 / 5 題'), findsOneWidget);
      await leaveRoom(tester);
    });

    testWidgets('a draft read while the paper waits on this device does not change it', (tester) async {
      final server = _Server()..refusal = FakeResponse.error(503, 'common.errUnavailable');
      final api = await studentApi(server.routes, exam: roomExam(pageSize: null));
      await openRoom(tester, api);
      await tester.enterText(keyed('exam-text'), '這台');
      await tapKey(tester, 'exam-submit');
      await tester.tap(keyed('exam-hand-in'));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(seconds: 3));
      }
      expect(keyed('outbox-waiting'), findsOneWidget);
      server.other({'i4': _text('這台'), 'i1': _optionA});
      _resume(tester);
      await tester.pump(const Duration(seconds: 11));
      await _some(tester);
      expect(find.text('已作答 1 / 5 題', skipOffstage: false), findsOneWidget);
      expect(keyed('outbox-waiting'), findsOneWidget);
      await leaveRoom(tester);
    });
  });
}
