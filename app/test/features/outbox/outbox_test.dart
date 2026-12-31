/// SDD §22.47: hand-ins, answers and check-ins that could not reach the server.
library;

import 'dart:async';
import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unicou_app/core/auth/auth_state.dart';
import 'package:unicou_app/core/storage/local_store.dart';
import 'package:unicou_app/core/storage/page_cache.dart';
import 'package:unicou_app/features/exam/exam_answer_view.dart';
import 'package:unicou_app/features/outbox/outbox.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/attendance_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../exam/exam_fixtures.dart';

final _items = [examItem('i2', type: 'text', prompt: '說明理由', withKey: false), examItem('i1', prompt: '1+1=?', withKey: false)];

FakeResponse _down() => FakeResponse.error(503, 'common.errUnavailable');

Map<String, Object?> _examReceipt() => {
  'submission_id': 'sub1',
  'rev': 1,
  'accepted_at': DateTime.now().millisecondsSinceEpoch,
  'revise_allowed': false,
  'answers': [
    {'item_id': 'i2', 'response_id': 'r2', 'rev': 1},
  ],
};

Map<String, Object?> _mine({int runNo = 1, Map<String, Object?>? submission, List<Map<String, Object?>> results = const []}) => {
  'source': 'live',
  'phase': 'open',
  'run_no': runNo,
  'answer_mode': 'individual',
  'submission': submission,
  'results': results,
};

/// A fake exam server: [online] false answers 503 to everything about the activity.
class _Server {
  bool online = true;
  int endsAt = DateTime.now().millisecondsSinceEpoch + 600000;
  String status = 'open';
  Map<String, Object?> mine = _mine();
  FakeResponse Function()? onSubmit;

  Future<FakeApi> api([Routes extra = const {}]) => signedInApi({
    ...activityRoutes(role: 'student'),
    'GET /activities/q1': (o) async =>
        online ? json(examJson(student: true, items: _items, status: status, endsAt: endsAt, mySubmission: submissionJson())) : _down(),
    'GET /activities/q1/my-response': (o) async => online ? json(mine) : _down(),
    'POST /activities/q1/submission': (o) async => online ? (onSubmit?.call() ?? json(_examReceipt())) : _down(),
    ...extra,
  }, me: meJson(id: 's1', role: 'student'));
}

/// Writes, then keeps the caller waiting: the gap between a press and its first request.
class _SlowStore extends OutboxStore {
  _SlowStore(this.gate);
  final Future<void> gate;

  @override
  Future<void> save(OutboxEntry e) async {
    await super.save(e);
    await gate;
  }
}

List<String?> _keys(FakeApi api, String path) => [for (final r in api.calls('POST', path)) r.headers['Idempotency-Key'] as String?];

Future<void> _reconnect(WidgetTester tester, FakeApi api) async {
  api.connectivity.add([ConnectivityResult.none]);
  await tester.pump();
  api.connectivity.add([ConnectivityResult.wifi]);
  await tester.pumpAndSettle();
}

/// Lets the immediate retries (1, 2, 4 s) run out.
Future<void> _exhaust(WidgetTester tester) async {
  for (final d in examSubmitRetryDelays) {
    await tester.pump(d);
    await tester.pump();
  }
  await tester.pumpAndSettle();
}

Future<void> _openExam(WidgetTester tester, FakeApi api, _Server server) async {
  await bootApp(tester, api, location: '/courses/c1/exam/q1', settle: false, size: const Size(600, 1600));
  await connectLive(
    tester,
    api,
    activities: [liveActivity(kind: 'exam', endsAt: server.endsAt, items: _items)],
  );
}

Future<void> _handInOffline(WidgetTester tester, _Server server) async {
  await tester.enterText(find.byKey(const ValueKey('exam-text')), '我的答案');
  await tester.pumpAndSettle();
  server.online = false;
  await tester.ensureVisible(find.byKey(const ValueKey('exam-submit')));
  await tester.tap(find.byKey(const ValueKey('exam-submit')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('exam-hand-in')));
  await tester.pump();
  await _exhaust(tester);
}

Future<String?> _stored(String key) async => (await SharedPreferences.getInstance()).getString(key);

/// A hand-in left on the device by an earlier run of the app.
Map<String, Object> _left({
  String user = 's1',
  int runNo = 1,
  int? endsAt,
  bool auto = false,
  bool fromDraft = false,
  List<String>? changed,
}) {
  final now = DateTime.now().millisecondsSinceEpoch;
  return {
    'uc.v1.u.$user.outbox.q1': jsonEncode({
      'send': {
        'kind': 'exam',
        'target': 'q1',
        'course': 'c1',
        'user': user,
        'key': '0192f0a0-0000-7000-8000-000000000001',
        'run': runNo,
        'answers': {
          'i2': {'text': '我的答案'},
        },
        'pressed_at': now - 30000,
        'saved_at': now - 30000,
        'ends_at': endsAt,
        'auto': auto,
        if (fromDraft) 'from_draft': true,
        'changed': ?changed,
      },
      'state': 'waiting',
    }),
  };
}

Future<void> _bootHome(WidgetTester tester, FakeApi api) async {
  await bootApp(tester, api, location: '/', settle: false);
  await pumpFrames(tester);
}

Future<void> _close(WidgetTester tester) => tester.pumpWidget(const SizedBox());

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('hand-in while the connection is down: kept on the device, sent once it is back, same key', (tester) async {
    final server = _Server();
    final api = await server.api();
    await _openExam(tester, api, server);
    await _handInOffline(tester, server);
    expect(find.byKey(const ValueKey('outbox-waiting')), findsOneWidget);
    expect(find.byKey(const ValueKey('exam-submitted')), findsNothing);
    expect(await _stored('uc.v1.u.s1.outbox.q1'), isNotNull);
    expect(await _stored('uc_exam_draft_s1_q1'), isNotNull);
    final before = api.calls('POST', '/activities/q1/submission').length;

    server.online = true;
    await _reconnect(tester, api);
    final calls = api.calls('POST', '/activities/q1/submission');
    expect(calls, hasLength(before + 1));
    expect(_keys(api, '/activities/q1/submission').toSet(), hasLength(1));
    expect(bodyOf(calls.last), bodyOf(calls.first));
    expect(find.byKey(const ValueKey('outbox-delivered')), findsOneWidget);
    expect(await _stored('uc.v1.u.s1.outbox.q1'), isNull);
    expect(await _stored('uc_exam_draft_s1_q1'), isNull);

    // Delivered once: nothing more goes out.
    await tester.pump(const Duration(minutes: 2));
    await _reconnect(tester, api);
    expect(api.calls('POST', '/activities/q1/submission'), hasLength(before + 1));
    await _close(tester);
  });

  testWidgets('without a connectivity event the backoff timer resends', (tester) async {
    final server = _Server();
    final api = await server.api();
    await _openExam(tester, api, server);
    await _handInOffline(tester, server);
    server.online = true;
    await tester.pump(outboxRetryDelays.first);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('outbox-delivered')), findsOneWidget);
    await _close(tester);
  });

  testWidgets('no hand-in is ever dropped: resends slow to one a minute, pause offline and go out when back', (tester) async {
    final server = _Server();
    final api = await server.api();
    await _openExam(tester, api, server);
    await _handInOffline(tester, server);
    int asked() => api.requests.where((r) => r.path == '/activities/q1/my-response').length;
    await tester.pump(const Duration(minutes: 3));
    for (var i = 0; i < 5; i++) {
      final n = asked();
      await tester.pump(outboxRetryDelays.last);
      expect(asked(), greaterThan(n), reason: 'still trying');
    }
    api.connectivity.add([ConnectivityResult.none]);
    await tester.pump(outboxRetryDelays.last * 2);
    final offline = asked();
    await tester.pump(const Duration(minutes: 30));
    expect(asked(), offline);
    server.online = true;
    api.connectivity.add([ConnectivityResult.wifi]);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('outbox-delivered')), findsOneWidget);
    await _close(tester);
  });

  testWidgets('too late: the server refuses, the student is told plainly and the answers stay', (tester) async {
    final server = _Server()..onSubmit = () => FakeResponse.error(409, 'live.errTimeUp');
    final api = await server.api();
    await _openExam(tester, api, server);
    await _handInOffline(tester, server);
    server.online = true;
    await _reconnect(tester, api);
    expect(find.byKey(const ValueKey('outbox-refused')), findsOneWidget);
    expect(find.textContaining('交卷失敗'), findsOneWidget);
    expect(find.byKey(const ValueKey('exam-submitted')), findsNothing);
    expect(await _stored('uc_exam_draft_s1_q1'), isNotNull);
    // Not tried again.
    final n = api.calls('POST', '/activities/q1/submission').length;
    await tester.pump(const Duration(minutes: 2));
    expect(api.calls('POST', '/activities/q1/submission'), hasLength(n));
    await tester.ensureVisible(find.byKey(const ValueKey('outbox-dismiss')));
    await tester.tap(find.byKey(const ValueKey('outbox-dismiss')));
    await tester.pumpAndSettle();
    expect(await _stored('uc.v1.u.s1.outbox.q1'), isNull);
    await _close(tester);
  });

  testWidgets('changing an answer drops the waiting hand-in: the old paper is never sent', (tester) async {
    final server = _Server();
    final api = await server.api();
    await _openExam(tester, api, server);
    await _handInOffline(tester, server);
    await tester.tap(find.byKey(const ValueKey('exam-review-back')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('exam-text')), '改過的答案');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('outbox-waiting')), findsNothing);
    final n = api.calls('POST', '/activities/q1/submission').length;
    server.online = true;
    await _reconnect(tester, api);
    await tester.pump(const Duration(minutes: 2));
    expect(api.calls('POST', '/activities/q1/submission'), hasLength(n));
    await _close(tester);
  });

  testWidgets('an edit while the resend is still asking the server: the old paper is not sent', (tester) async {
    final server = _Server();
    final gate = Completer<void>();
    var hold = false;
    final api = await server.api({
      'GET /activities/q1/my-response': (o) async {
        if (!server.online) return _down();
        if (hold) await gate.future;
        return json(server.mine);
      },
    });
    await _openExam(tester, api, server);
    await _handInOffline(tester, server);
    await tester.tap(find.byKey(const ValueKey('exam-review-back')));
    await tester.pumpAndSettle();
    final n = api.calls('POST', '/activities/q1/submission').length;
    server.online = true;
    hold = true;
    api.connectivity.add([ConnectivityResult.none]);
    await tester.pump();
    api.connectivity.add([ConnectivityResult.wifi]);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.enterText(find.byKey(const ValueKey('exam-text')), '改過的答案');
    await tester.pump(const Duration(milliseconds: 100));
    gate.complete();
    await tester.pump(const Duration(seconds: 1));
    expect(api.calls('POST', '/activities/q1/submission'), hasLength(n));
    await _close(tester);
  });

  test('discarded while the press is still being written down: nothing is sent', () async {
    final api = await signedInApi(const {});
    final gate = Completer<void>();
    final container = ProviderContainer(overrides: [...api.overrides(), outboxStoreProvider.overrideWithValue(_SlowStore(gate.future))]);
    addTearDown(container.dispose);
    container.read(authStateProvider.notifier).set(SignedIn.fromJson(meJson(id: 's1', role: 'student')));
    final sub = container.listen(outboxProvider, (_, _) {});
    addTearDown(sub.close);
    // The restore of earlier entries, which building the outbox starts, is over.
    await pumpEventQueue();
    final sending = container
        .read(outboxProvider.notifier)
        .send(
          const PendingSend(kind: SendKind.exam, targetId: 'q1', courseId: 'c1', userId: 's1', key: 'k1'),
          retryDelays: const [],
        );
    await container.read(outboxProvider.notifier).discard('q1');
    gate.complete();
    expect(await sending, isNull);
    expect(api.calls('POST', '/activities/q1/submission'), isEmpty);
    expect(await _stored('uc.v1.u.s1.outbox.q1'), isNull);
  });

  testWidgets('after a restart the hand-in left on the device is sent with its key, from any page', (tester) async {
    final server = _Server();
    SharedPreferences.setMockInitialValues(_left(endsAt: server.endsAt));
    final api = await server.api();
    await _bootHome(tester, api);
    expect(_keys(api, '/activities/q1/submission'), ['0192f0a0-0000-7000-8000-000000000001']);
    expect(await _stored('uc.v1.u.s1.outbox.q1'), isNull);
    await _close(tester);
  });

  group('opened on the saved account, before the server has confirmed it', () {
    /// Two hand-ins of s1 are waiting on the device, and s1's account is saved.
    Future<void> left(_Server server) async {
      final one = _left(endsAt: server.endsAt);
      SharedPreferences.setMockInitialValues({
        ...one,
        'uc.v1.u.s1.outbox.q2': (one.values.single as String).replaceAll('"q1"', '"q2"').replaceAll('000001"', '000002"'),
      });
      await PageCache(const LocalStore(), DateTime.now).write('s1', CacheEntry.account, meJson(id: 's1', role: 'student'));
    }

    Iterable<String> sent(FakeApi api) => [
      for (final r in api.requests)
        if (r.path.startsWith('/activities/')) '${r.method} ${r.path}',
    ];

    testWidgets('no connection: both stay queued, and go out once the check gets through', (tester) async {
      final server = _Server();
      await left(server);
      var online = false;
      final api = await server.api({'GET /me': (o) async => online ? json(meJson(id: 's1', role: 'student')) : _down()});
      await _bootHome(tester, api);
      expect(sent(api), isEmpty);
      for (final id in ['q1', 'q2']) {
        expect(jsonDecode((await _stored('uc.v1.u.s1.outbox.$id'))!), containsPair('state', 'waiting'));
      }
      online = true;
      await tester.pump(outboxRetryDelays.first * 2);
      await pumpFrames(tester);
      expect(_keys(api, '/activities/q1/submission'), ['0192f0a0-0000-7000-8000-000000000001']);
      expect(await _stored('uc.v1.u.s1.outbox.q1'), isNull);
      await _close(tester);
      await tester.pump(const Duration(minutes: 1));
    });

    testWidgets("somebody else answers: neither is sent as theirs, and both wait for s1's next sign-in", (tester) async {
      final server = _Server();
      await left(server);
      final answer = Completer<FakeResponse>();
      final api = await server.api({'GET /me': (o) => answer.future});
      await _bootHome(tester, api);
      answer.complete(json(meJson(id: 's2', role: 'student')));
      await pumpFrames(tester);
      await tester.pump(const Duration(minutes: 2));
      expect(sent(api), isEmpty);
      expect(await _stored('uc.v1.u.s1.outbox.q1'), isNotNull);
      expect(await _stored('uc.v1.u.s1.outbox.q2'), isNotNull);
      await _close(tester);
      await tester.pump(const Duration(minutes: 1));
    });
  });

  testWidgets('the server already has it (response lost, results since stored): shown as delivered, not sent again', (tester) async {
    final server = _Server()
      ..status = 'closed'
      ..mine = _mine(
        submission: submissionJson(status: 'submitted', submittedAt: DateTime.now().millisecondsSinceEpoch - 29000),
        results: [
          {
            'item_id': 'i2',
            'answer': {'text': '我的答案'},
            'rev': 1,
            'submitted_at': DateTime.now().millisecondsSinceEpoch - 29000,
          },
        ],
      );
    SharedPreferences.setMockInitialValues(_left());
    final api = await server.api();
    await _bootHome(tester, api);
    expect(api.calls('POST', '/activities/q1/submission'), isEmpty);
    expect(await _stored('uc.v1.u.s1.outbox.q1'), isNull);
    await _close(tester);
  });

  group('the paper is at the server without this hand-in (SDD §22.70)', () {
    final now = DateTime.now().millisecondsSinceEpoch;
    Map<String, Object?> paper(String text, {int ago = 600000}) => _mine(
      submission: submissionJson(status: 'submitted', submittedAt: now - ago),
      results: [
        {
          'item_id': 'i2',
          'answer': {'text': text},
          'rev': 1,
          'submitted_at': now - ago,
        },
      ],
    );

    Future<(FakeApi, String?)> boot(WidgetTester tester, _Server server, Map<String, Object> left) async {
      SharedPreferences.setMockInitialValues(left);
      final api = await server.api();
      await _bootHome(tester, api);
      return (api, await _stored('uc.v1.u.s1.outbox.q1'));
    }

    int posts(FakeApi api) => api.calls('POST', '/activities/q1/submission').length;

    testWidgets('by itself with nothing unsent, settled from a draft saved long before: that is it', (tester) async {
      final server = _Server()
        ..status = 'closed'
        ..mine = paper('另一台');
      final (api, stored) = await boot(tester, server, _left(auto: true, fromDraft: true));
      expect(posts(api), 0);
      expect(stored, isNull);
      await _close(tester);
    });

    testWidgets('by itself, only what was changed is looked for: emptied here and not in it, whatever else is', (tester) async {
      final server = _Server()
        ..status = 'closed'
        ..mine = paper('另一台');
      final (api, stored) = await boot(tester, server, _left(auto: true, changed: ['i1']));
      expect(posts(api), 0);
      expect(stored, isNull);
      await _close(tester);
    });

    testWidgets('by itself with a change that is in it: that is it', (tester) async {
      final server = _Server()
        ..status = 'closed'
        ..mine = paper('我的答案');
      final (api, stored) = await boot(tester, server, _left(auto: true, changed: ['i2', 'i1']));
      expect(posts(api), 0);
      expect(stored, isNull);
      await _close(tester);
    });

    for (final left in [
      _left(auto: true, changed: ['i2']),
      _left(),
    ]) {
      final pressed = !jsonEncode(left).contains('changed');
      testWidgets('${pressed ? 'pressed' : 'by itself'}, not in it: the server is asked, and refused, the student is told what counts', (
        tester,
      ) async {
        // Handed in by the other device after this one.
        final server = _Server()
          ..mine = paper('另一台', ago: 1000)
          ..onSubmit = () => FakeResponse.error(409, 'live.errAlreadyAnswered');
        final (api, stored) = await boot(tester, server, left);
        expect(posts(api), 1);
        expect(stored, contains(outboxSavedOnly));
        await _close(tester);
      });

      testWidgets('${pressed ? 'pressed' : 'by itself'}, not in it, and the server takes it: no word of loss', (tester) async {
        final server = _Server()..mine = paper('另一台', ago: 1000);
        final (api, stored) = await boot(tester, server, left);
        expect(posts(api), 1);
        expect((bodyOf(api.calls('POST', '/activities/q1/submission').single))['changed'], pressed ? isNull : ['i2']);
        expect(stored, isNull);
        await _close(tester);
      });

      testWidgets('${pressed ? 'pressed' : 'by itself'}, an older server that allows revising: it decides all the same', (tester) async {
        final server = _Server()..mine = paper('另一台', ago: 1000);
        SharedPreferences.setMockInitialValues(left);
        final api = await server.api({
          'GET /activities/q1': (o) async =>
              json(examJson(student: true, items: _items, endsAt: server.endsAt, allowRevise: true, mySubmission: submissionJson())),
        });
        await _bootHome(tester, api);
        expect(posts(api), 1);
        expect(await _stored('uc.v1.u.s1.outbox.q1'), isNull);
        await _close(tester);
      });
    }

    for (final (left, code) in [
      (_left(auto: true, fromDraft: true), outboxSavedAll),
      (_left(auto: true, changed: ['i2']), outboxSavedOnly),
      (_left(), outboxSavedOnly),
    ]) {
      testWidgets('my time is over, the class still writes: the saved answers count ($code, ${jsonEncode(left).length})', (tester) async {
        final server = _Server()
          ..mine = _mine(submission: submissionJson())
          ..onSubmit = () => FakeResponse.error(409, 'live.errTimeUp');
        final (_, stored) = await boot(tester, server, left);
        expect(stored, contains('"$code"'));
        await _close(tester);
      });
    }

    testWidgets('turned away for another reason while nothing is handed in: said as before', (tester) async {
      final server = _Server()
        ..mine = _mine(submission: submissionJson())
        ..onSubmit = () => FakeResponse.error(409, 'exam.errItemNotAssigned');
      final (_, stored) = await boot(tester, server, _left());
      expect(stored, contains('exam.errItemNotAssigned'));
      await _close(tester);
    });

    test('what is written down keeps how it was sent', () {
      const send = PendingSend(kind: SendKind.exam, targetId: 'q1', courseId: 'c1', userId: 's1', key: 'k', auto: true, fromDraft: true);
      expect(PendingSend.fromJson(jsonDecode(jsonEncode(send.toJson())) as Map<String, dynamic>).fromDraft, isTrue);
      const other = PendingSend(kind: SendKind.exam, targetId: 'q1', courseId: 'c1', userId: 's1', key: 'k', auto: true, changed: ['i1']);
      final back = PendingSend.fromJson(jsonDecode(jsonEncode(other.toJson())) as Map<String, dynamic>);
      expect(back.fromDraft, isFalse);
      expect(back.changed, ['i1']);
    });
  });

  testWidgets('a second vote equal to the first is still sent, with how sure the student was', (tester) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final first = {
      'item_id': 'i2',
      'answer': {'text': '我的答案'},
      'rev': 1,
      'submitted_at': now - 120000,
    };
    final server = _Server()..mine = _mine(results: [first]);
    SharedPreferences.setMockInitialValues({
      'uc.v1.u.s1.outbox.q1': jsonEncode({
        'send': {
          'kind': 'answer',
          'target': 'q1',
          'course': 'c1',
          'user': 's1',
          'key': '0192f0a0-0000-7000-8000-000000000002',
          'run': 1,
          'answers': {
            'i2': {'text': '我的答案'},
          },
          'confidence': 'sure',
          'second_vote': true,
          'pressed_at': now - 30000,
          'saved_at': now - 30000,
        },
        'state': 'waiting',
      }),
    });
    final api = await server.api({
      'POST /activities/q1/responses': (o) async => json({'item_id': 'i2', 'rev': 2, 'accepted_at': now}),
    });
    await _bootHome(tester, api);
    final sent = api.calls('POST', '/activities/q1/responses');
    expect(sent, hasLength(1));
    expect((sent.single.data as Map)['confidence'], 'sure');
    expect(await _stored('uc.v1.u.s1.outbox.q1'), isNull);
    await _close(tester);
  });

  testWidgets('a reset run: the old paper is not sent into the new one', (tester) async {
    final server = _Server()..mine = _mine(runNo: 2);
    SharedPreferences.setMockInitialValues(_left());
    final api = await server.api();
    await _bootHome(tester, api);
    expect(api.calls('POST', '/activities/q1/submission'), isEmpty);
    expect(await _stored('uc.v1.u.s1.outbox.q1'), contains('"state":"reset"'));
    await _close(tester);
  });

  testWidgets('more time given after the countdown handed in: not sent, so the extra time is not used up', (tester) async {
    final server = _Server();
    SharedPreferences.setMockInitialValues(_left(endsAt: server.endsAt - 300000, auto: true));
    final api = await server.api();
    await _bootHome(tester, api);
    expect(api.calls('POST', '/activities/q1/submission'), isEmpty);
    expect(await _stored('uc.v1.u.s1.outbox.q1'), contains('"state":"reopened"'));
    await _close(tester);
  });

  testWidgets('more time given after the student handed in themselves: their paper is sent', (tester) async {
    final server = _Server();
    SharedPreferences.setMockInitialValues(_left(endsAt: server.endsAt - 300000));
    final api = await server.api();
    await _bootHome(tester, api);
    expect(api.calls('POST', '/activities/q1/submission'), hasLength(1));
    await _close(tester);
  });

  testWidgets('a make-up since the press: nothing from the earlier sitting goes into it', (tester) async {
    final server = _Server();
    SharedPreferences.setMockInitialValues(_left(endsAt: server.endsAt - 300000));
    final api = await server.api({
      'GET /activities/q1': (o) async => json({
        ...examJson(student: true, items: _items, endsAt: server.endsAt - 300000, mySubmission: submissionJson()),
        'my_window': {'state': 'makeup', 'ends_at': server.endsAt},
        'my_ends_at': server.endsAt,
      }),
    });
    await _bootHome(tester, api);
    expect(api.calls('POST', '/activities/q1/submission'), isEmpty);
    expect(await _stored('uc.v1.u.s1.outbox.q1'), contains('"state":"reopened"'));
    await _close(tester);
  });

  testWidgets('Safe Exam Browser refusal on a resend is final: nothing is sent and arrival is not claimed either way', (tester) async {
    SharedPreferences.setMockInitialValues(_left());
    final api = await _Server().api({'GET /activities/q1/my-response': (o) async => FakeResponse.error(403, 'seb.errRequired')});
    await _bootHome(tester, api);
    expect(api.calls('POST', '/activities/q1/submission'), isEmpty);
    expect(await _stored('uc.v1.u.s1.outbox.q1'), allOf(contains('"state":"refused"'), contains('"verified":false')));
    await _close(tester);
  });

  testWidgets('another account\'s entry is left alone', (tester) async {
    SharedPreferences.setMockInitialValues(_left(user: 'someone-else'));
    final api = await _Server().api();
    await _bootHome(tester, api);
    expect(api.calls('POST', '/activities/q1/submission'), isEmpty);
    await _close(tester);
  });

  testWidgets('live answer: waiting while the server is unreachable, then sent; the typed answer survives a reload', (tester) async {
    var online = false;
    Completer<void>? gate;
    final api = await signedInApi({
      ...activityRoutes(
        role: 'student',
        activity: activityJson(status: 'open', withKey: false),
      ),
      'GET /activities/q1/my-response': (o) async {
        await gate?.future;
        return online ? json(_mine()) : _down();
      },
      'POST /activities/q1/responses': (o) async =>
          online ? json({'response_id': 'r1', 'rev': 1, 'accepted_at': DateTime.now().millisecondsSinceEpoch}) : _down(),
    }, me: meJson(id: 's1', role: 'student'));
    await bootApp(tester, api, location: '/courses/c1/live', settle: false);
    await connectLive(tester, api, activities: [liveActivity()]);
    await tester.tap(find.byKey(const ValueKey('option-1')));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 500)); // the draft is written once typing pauses
    expect(await _stored('uc_exam_draft_s1_q1'), contains('o2'));
    await tester.tap(find.byKey(const ValueKey('submit-answer')));
    await tester.pump();
    await _exhaust(tester);
    expect(find.byKey(const ValueKey('outbox-waiting')), findsOneWidget);
    expect(find.byKey(const ValueKey('answered')), findsNothing);
    // It did not get through: only now does the button offer to send it again.
    Finder label(String text) => find.descendant(of: find.byKey(const ValueKey('submit-answer')), matching: find.text(text));
    expect(label('立即重送'), findsOneWidget);
    // That one is on its way: "being sent" again, until it is back here.
    gate = Completer<void>();
    await tester.tap(find.byKey(const ValueKey('submit-answer')));
    await tester.pump();
    expect(label('送出中…'), findsOneWidget);
    gate.complete();
    gate = null;
    await tester.pumpAndSettle();
    expect(label('立即重送'), findsOneWidget);

    online = true;
    await _reconnect(tester, api);
    expect(find.byKey(const ValueKey('outbox-delivered')), findsOneWidget);
    expect(_keys(api, '/activities/q1/responses').toSet(), hasLength(1));
    expect(await _stored('uc_exam_draft_s1_q1'), isNull);
    await _close(tester);
  });

  testWidgets('a live answer typed but not sent comes back after a reload', (tester) async {
    SharedPreferences.setMockInitialValues({
      'uc_exam_draft_s1_q1': jsonEncode({
        'user': 's1',
        'run': 1,
        'answers': {
          'i1': {'text': '打到一半'},
        },
      }),
    });
    final api = await signedInApi({
      ...activityRoutes(
        role: 'student',
        activity: activityJson(status: 'open', withKey: false),
      ),
    }, me: meJson(id: 's1', role: 'student'));
    await bootApp(tester, api, location: '/courses/c1/live', settle: false);
    await connectLive(tester, api, activities: [liveActivity(type: 'text')]);
    expect(find.text('打到一半'), findsOneWidget);
    await _close(tester);
  });

  testWidgets('check-in waits for the server and stamps when it gets through', (tester) async {
    var online = false;
    final api = await signedInApi({
      ...attendanceRoutes(role: 'student'),
      'POST /attendance/a1/check-in': (o) async =>
          online ? json({'status': 'late', 'checked_in_at': DateTime.now().millisecondsSinceEpoch, 'gps_flag': 'none'}) : _down(),
    }, me: meJson(id: 's1', role: 'student'));
    await bootApp(tester, api, location: '/courses/c1/attendance', settle: false);
    await connectLive(tester, api, attendance: [liveSheet()]);
    await tester.tap(find.byKey(const ValueKey('check-in')));
    await tester.pump();
    await _exhaust(tester);
    expect(find.byKey(const ValueKey('outbox-waiting')), findsOneWidget);
    expect(find.byKey(const ValueKey('check-in-result')), findsNothing);

    online = true;
    await _reconnect(tester, api);
    expect(find.byKey(const ValueKey('check-in-result')), findsOneWidget);
    expect(_keys(api, '/attendance/a1/check-in').toSet(), hasLength(1));
    await _close(tester);
  });

  testWidgets('an old attendance code is not resent (it would count as a wrong one)', (tester) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    SharedPreferences.setMockInitialValues({
      'uc.v1.u.s1.outbox.a1': jsonEncode({
        'send': {'kind': 'checkIn', 'target': 'a1', 'course': 'c1', 'user': 's1', 'key': 'k', 'code': '123456', 'saved_at': now - 60000},
        'state': 'waiting',
      }),
    });
    final api = await signedInApi({
      ...attendanceRoutes(role: 'student'),
      'GET /courses/c1/live': (o) async => json({'server_now': 0, 'attendance': <Object>[], 'activities': <Object>[]}),
    }, me: meJson(id: 's1', role: 'student'));
    await _bootHome(tester, api);
    expect(api.calls('POST', '/attendance/a1/check-in'), isEmpty);
    expect(await _stored('uc.v1.u.s1.outbox.a1'), contains('outbox.codeExpired'));
    // The code is not kept once there is nothing left to send.
    expect(await _stored('uc.v1.u.s1.outbox.a1'), isNot(contains('123456')));
    await _close(tester);
  });

  testWidgets('outbox storage and receipts isolate accounts sharing the same device', (tester) async {
    const store = OutboxStore();
    const s1Send = PendingSend(kind: SendKind.exam, targetId: 'q1', courseId: 'c1', userId: 's1', key: 'k1', pressedAt: 10);
    const s2Send = PendingSend(kind: SendKind.exam, targetId: 'q1', courseId: 'c1', userId: 's2', key: 'k2', pressedAt: 20);
    SharedPreferences.setMockInitialValues({
      'uc.v1.u.s2.outbox.q2': jsonEncode({
        'send': {'kind': 'exam', 'target': 'q2', 'course': 'c1', 'user': 's2', 'key': 'k2b'},
        'state': 'waiting',
      }),
    });
    await store.save(const OutboxEntry(s1Send, SendState.waiting));
    await store.save(const OutboxEntry(s2Send, SendState.waiting));

    // User s1 only sees s1's entry and cannot read s2's.
    final s1List = await store.all(userId: 's1');
    expect(s1List.map((e) => e.send.key), ['k1']);
    expect(await store.load('q2', userId: 's1'), isNull);

    // User s2 sees both s2 entries.
    final s2List = await store.all(userId: 's2');
    expect(s2List.map((e) => e.send.key).toSet(), {'k2', 'k2b'});

    // SendReceipts survives SignedOut (SEB exam-ended page) but resets when a different user signs in.
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(authStateProvider.notifier).set(SignedIn.fromJson(meJson(id: 's1', role: 'student')));
    container.read(sendReceiptsProvider.notifier).keep(const OutboxEntry(s1Send, SendState.delivered));
    container.read(authStateProvider.notifier).set(const SignedOut());
    expect(container.read(sendReceiptsProvider), contains('q1'));
    container.read(authStateProvider.notifier).set(SignedIn.fromJson(meJson(id: 's2', role: 'student')));
    expect(container.read(sendReceiptsProvider), isEmpty);
  });
}
