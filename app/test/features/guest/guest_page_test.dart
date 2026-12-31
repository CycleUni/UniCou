import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unicou_app/core/storage/local_store.dart';
import 'package:unicou_app/features/guest/guest_page.dart';
import 'package:unicou_app/features/guest/guest_store.dart';

import '../../helpers/fake_api.dart';

Map<String, Object?> _view({String id = 'q1', String status = 'open', bool revealed = false, Map<String, Object?>? mine}) => {
  'activity': {
    'id': id,
    'course_id': 'c1',
    'kind': 'question',
    'title': '',
    'status': status,
    'revealed': revealed,
    'allow_revise': false,
    'created_at': 1,
    'items': [
      {
        'id': 'i1',
        'type': 'single',
        'prompt': 'Question $id',
        'options': [
          {'id': 'o1', 'label': 'A', if (revealed) 'is_correct': true},
          {'id': 'o2', 'label': 'B', if (revealed) 'is_correct': false},
        ],
      },
    ],
  },
  'mine': {
    'results': [?mine],
  },
  'stats': revealed
      ? {
          'stats': {
            'answered_count': 1,
            'roster_count': 2,
            'items': [
              {
                'item_id': 'i1',
                'answered_count': 1,
                'option_counts': {'o1': 1},
              },
            ],
          },
        }
      : null,
  'display_name': '',
};

/// A guest backend: one question `q1` behind ABC123; [next] is what follows it.
class _Server {
  Map<String, Object?>? mine;
  var revealed = false;
  Map<String, Object?>? next;

  Routes get routes => {
    'POST /public/join': (o) async {
      final code = bodyOf(o)['code'];
      return switch (code) {
        'ABC123' => json({'activity_id': 'q1', 'guest_token': 't' * 43, 'display_name': ''}),
        'DEF456' => json({'activity_id': 'q2', 'guest_token': 'u' * 43, 'display_name': ''}),
        _ => FakeResponse.error(404, 'public.errCodeInvalid'),
      };
    },
    'GET /public/activities/q1': (o) async => json(_view(revealed: revealed, mine: mine)),
    'GET /public/activities/q2': (o) async => json(_view(id: 'q2')),
    'POST /public/activities/q1/responses': (o) async {
      mine = {'item_id': 'i1', 'answer': bodyOf(o)['answer'], if (revealed) 'is_correct': true};
      return json({'item_id': 'i1'}, 201);
    },
    'POST /public/activities/q1/ticket': (o) async => json({
      'protocols': ['unicou.v1', 'ticket.g'],
    }),
    'POST /public/activities/q2/ticket': (o) async => json({
      'protocols': ['unicou.v1', 'ticket.g'],
    }),
    'GET /public/next': (o) async => json({'next': next}),
  };
}

Finder _key(String k) => find.byKey(ValueKey(k));

Future<void> _join(WidgetTester tester, FakeApi api) async {
  await tester.tap(_key('guest-join'));
  await pumpFrames(tester);
  api.live.last.open();
  await pumpFrames(tester);
}

/// Takes the page down, so no timer outlives the test.
Future<void> _leave(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 30));
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('asks for the next question less often the longer it waits, and stops after an hour', () {
    expect(guestPollDelay(Duration.zero), const Duration(seconds: 10));
    expect(guestPollDelay(const Duration(minutes: 3)), const Duration(seconds: 20));
    expect(guestPollDelay(const Duration(minutes: 30)), const Duration(seconds: 30));
    expect(guestPollDelay(const Duration(hours: 1)), isNull);
  });

  testWidgets('signed out: code → question → sent → result, with the guest token only on guest routes', (tester) async {
    final server = _Server();
    final api = FakeApi(server.routes);
    await bootApp(tester, api, location: '/guest?code=abc123', settle: false);
    await tester.enterText(find.descendant(of: _key('guest-nickname'), matching: find.byType(EditableText)), '小明');
    await _join(tester, api);
    expect(bodyOf(api.calls('POST', '/public/join').single), {'code': 'ABC123', 'nickname': '小明'});
    expect(api.live.last.uri.path, endsWith('/public/activities/q1/ws'));

    expect(_key('guest-sign-in'), findsNothing);
    await tester.tap(_key('guest-option-o1'));
    await tester.pump();
    await tester.tap(_key('guest-send'));
    await pumpFrames(tester);
    final sent = api.calls('POST', '/public/activities/q1/responses').single;
    expect(bodyOf(sent)['answer'], {
      'options': ['o1'],
    });
    expect(sent.headers['X-Guest-Token'], 't' * 43);
    expect(sent.headers['Idempotency-Key'], isNotNull);
    expect(_key('submitted-receipt'), findsOneWidget);
    expect(_key('guest-send'), findsNothing);
    expect(_key('guest-sign-in'), findsOneWidget);

    server.revealed = true;
    server.mine = {...server.mine!, 'is_correct': true};
    await tester.pump(const Duration(seconds: 4));
    api.live.last.push('activity.updated', seq: 2);
    await pumpFrames(tester);
    expect(find.text('答對了'), findsOneWidget);
    expect(_key('bar-count-0'), findsOneWidget);
    expect(_key('guest-option-o1'), findsNothing, reason: 'the votes say the options');
    await _leave(tester);
  });

  testWidgets('the channel going down while the guest is still choosing starts reading the question instead', (tester) async {
    final api = FakeApi(_Server().routes);
    await bootApp(tester, api, location: '/guest?code=ABC123', settle: false);
    await _join(tester, api);
    await tester.tap(_key('guest-option-o1'));
    await tester.pump(const Duration(seconds: 20));
    int reads() => api.calls('GET', '/public/activities/q1').length;
    final before = reads();

    api.live.last.serverClose(1006);
    // Three connections in a row fail: the socket counts as down.
    for (var i = 0; i < 2; i++) {
      final n = api.live.connections.length;
      for (var s = 0; s < 60 && api.live.connections.length == n; s++) {
        await tester.pump(const Duration(seconds: 1));
      }
      api.live.last.failHandshake();
      await pumpFrames(tester);
    }
    await tester.pump(const Duration(seconds: 13));
    await pumpFrames(tester);
    expect(reads(), greaterThan(before));
    expect(api.calls('GET', '/public/next'), isEmpty, reason: 'there is still something to do here');
    await _leave(tester);
  });

  testWidgets('goes on to the next guest question of the class without the code again', (tester) async {
    final server = _Server()
      ..mine = {
        'item_id': 'i1',
        'answer': {
          'options': ['o1'],
        },
      };
    final api = FakeApi(server.routes);
    await bootApp(tester, api, location: '/guest?code=ABC123', settle: false);
    await _join(tester, api);
    await tester.pump(const Duration(seconds: 15));
    await pumpFrames(tester);
    expect(api.calls('GET', '/public/next'), isNotEmpty);
    expect(find.text('Question q1'), findsOneWidget);

    server.next = {'activity_id': 'q2', 'code': 'DEF456'};
    await tester.pump(const Duration(seconds: 25));
    await pumpFrames(tester);
    expect(find.text('Question q2'), findsOneWidget);
    await _leave(tester);
  });

  testWidgets('a wrong code says so and joins nothing', (tester) async {
    final api = FakeApi(_Server().routes);
    await bootApp(tester, api, location: '/guest?code=ZZZZZZ');
    await tester.tap(_key('guest-join'));
    await tester.pumpAndSettle();
    expect(_key('guest-code'), findsOneWidget);
    expect(api.live.connections, isEmpty);
  });

  testWidgets('narrow and large text: no overflow', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final server = _Server()..revealed = true;
    final api = FakeApi(server.routes);
    await bootApp(tester, api, location: '/guest?code=ABC123', size: const Size(360, 640), settle: false);
    await _join(tester, api);
    expect(find.text('Question q1'), findsOneWidget);
    final e = tester.takeException();
    if (e is FlutterError) debugPrint(e.toStringDeep());
    expect(e, isNull);
    await _leave(tester);
  });

  Future<FakeApi> held(Routes claim) async {
    final store = GuestStore(const LocalStore(), DateTime.now);
    await store.add('t' * 43, 'q1', 'ABC123');
    return signedInApi({'GET /me/home': (o) async => FakeResponse.error(500, 'common.errInternal'), ...claim});
  }

  testWidgets('signed in later: asked first, then moved by the secret this device holds', (tester) async {
    final api = await held({
      'POST /me/guest-claims': (o) async => json({
        'results': ['claimed'],
      }),
    });
    await bootApp(tester, api, location: '/guest?code=NOPE00', settle: false);
    await pumpFrames(tester);
    expect(_key('guest-claim-notice'), findsOneWidget);
    expect(api.calls('POST', '/me/guest-claims'), isEmpty, reason: 'a shared device is asked first');
    await tester.tap(_key('guest-claim'));
    await pumpFrames(tester);
    expect(bodyOf(api.calls('POST', '/me/guest-claims').single), {
      'guest_tokens': ['t' * 43],
    });
    expect(_key('guest-claim-notice'), findsNothing);
    expect(await GuestStore(const LocalStore(), DateTime.now).read(), isEmpty);
    await _leave(tester);
  });

  testWidgets('the question on screen claimed: Home, and nothing more is asked with the spent token', (tester) async {
    final api = await held({
      ..._Server().routes,
      'POST /me/guest-claims': (o) async => json({
        'results': ['claimed'],
      }),
    });
    await bootApp(tester, api, location: '/guest?code=ABC123', settle: false);
    await pumpFrames(tester);
    expect(find.text('Question q1'), findsOneWidget);
    await tester.tap(_key('guest-claim'));
    await pumpFrames(tester);
    expect(find.text('Question q1'), findsNothing);
    expect(api.calls('GET', '/me/home'), isNotEmpty);
    int asked() => api.requests.where((r) => r.path.contains('/public/')).length;
    final before = asked();
    await tester.pump(const Duration(minutes: 2));
    expect(asked(), before);
    await _leave(tester);
  });

  testWidgets('"sign in to keep" claims by itself; a question still running stays for later', (tester) async {
    final api = await held({
      'POST /me/guest-claims': (o) async => json({
        'results': ['pending'],
      }),
    });
    await GuestStore(const LocalStore(), DateTime.now).intendClaim();
    await bootApp(tester, api, location: '/guest?code=NOPE00', settle: false);
    await pumpFrames(tester);
    expect(api.calls('POST', '/me/guest-claims'), hasLength(1));
    expect(_key('guest-claim-notice'), findsOneWidget);
    expect(await GuestStore(const LocalStore(), DateTime.now).read(), hasLength(1));
    await _leave(tester);
  });

  test('what was joined more than 7 days ago is no longer held', () async {
    final now = DateTime(2026, 12, 1);
    await GuestStore(const LocalStore(), () => now.subtract(const Duration(days: 8))).add('t' * 43, 'q1', 'ABC123');
    expect(await GuestStore(const LocalStore(), () => now).read(), isEmpty);
  });
}
