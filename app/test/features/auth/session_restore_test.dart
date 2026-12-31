import 'dart:async';

import 'package:dio/dio.dart' show DioException;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show SizedBox;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unicou_app/core/auth/auth_state.dart';
import 'package:unicou_app/core/auth/session.dart';
import 'package:unicou_app/core/network/api_client.dart';
import 'package:unicou_app/core/network/providers.dart';
import 'package:unicou_app/core/network/token_store.dart';
import 'package:unicou_app/core/network/token_stores.dart';
import 'package:unicou_app/core/push/push_service.dart';
import 'package:unicou_app/core/storage/page_cache.dart';
import 'package:unicou_app/features/seb/exam_browser.dart';

import '../../helpers/fake_api.dart';
import 'session_test.dart' show MemoryKv;

const _terms = {'version': '1', 'accepted_at': 1};

Map<String, dynamic> _me(String id, {Object? terms = _terms, String name = '王老師', Map<String, Object?> more = const {}}) => {
  ...meJson(id: id, name: name),
  'terms': terms,
  ...more,
};

FakeResponse _tokens(String id, {Map<String, dynamic>? user}) => json({
  'access_token': 'at-$id',
  'refresh_token': 'rt-$id',
  'access_expires_at': DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch,
  'user': user ?? _me(id),
});

/// Taking this device off the account's notifications asks the server, as with a registered token.
class _AskingPush extends PushService {
  _AskingPush(this._ref) : super(_ref);
  final Ref _ref;
  @override
  Future<void> unregister() => _ref.read(apiClientProvider).dio.delete<void>('/me/push-tokens/t');
}

/// A keystore that cannot be emptied for now.
class _StuckStore extends NativeTokenStore {
  _StuckStore(super.kv);
  bool stuck = false;
  @override
  Future<void> clear() => stuck ? throw StateError('keystore') : super.clear();
}

/// One start of the App on what the device kept.
class _Run {
  _Run(this.api, this.c);
  final FakeApi api;
  final ProviderContainer c;

  SessionService get session => c.read(sessionProvider);
  AuthState get auth => c.read(authStateProvider);
  String? get user => switch (auth) {
    SignedIn(:final userId) => userId,
    _ => null,
  };
  SessionNotice? get notice => c.read(sessionNoticeProvider);
  List<String> get asked => [for (final r in api.requests) '${r.method} ${r.path}'];
  Future<AppError?> get(String path) => failureOf(c.read(apiClientProvider).dio.get<dynamic>(path));
  Future<AppError?> post(String path) => failureOf(c.read(apiClientProvider).dio.post<dynamic>(path, data: {'text': 'x'}));
}

Future<void> _settle([int ms = 30]) => Future<void>.delayed(Duration(milliseconds: ms));

Future<Set<String>> _entries() async => {
  for (final k in (await SharedPreferences.getInstance()).getKeys())
    if (k.contains('page_cache')) k,
};

WebTokenStore _web() => WebTokenStore(sameOrigin: false, readCookieHints: () => '');

void main() {
  late MemoryKv kv;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    kv = MemoryKv();
  });

  _Run run(Routes routes, {TokenStore? store, String? examCode, bool examBrowser = false, PushService Function(Ref)? push}) {
    final api = FakeApi({
      'GET /me/home': (o) async => json({'ok': true}),
      'POST /things': (o) async => json({'ok': true}),
      ...routes,
    }, store: store ?? NativeTokenStore(kv));
    final c = ProviderContainer(
      overrides: [
        ...api.overrides(),
        examLoginCodeProvider.overrideWithValue(examCode),
        examBrowserProvider.overrideWithValue(examBrowser),
        if (push != null) pushServiceProvider.overrideWith(push),
      ],
    );
    addTearDown(c.dispose);
    return _Run(api, c);
  }

  /// u1 signed in on this device earlier; by now a phone's access token has run out.
  Future<void> usedBefore({Map<String, dynamic>? me, bool expired = true}) async {
    final r = run({'POST /auth/login': (o) async => _tokens('u1', user: me)});
    await r.session.login(email: 'a@b.c', password: 'x');
    expect(r.user, 'u1');
    await _settle();
    if (expired) await (kv..values.remove(NativeTokenStore.accessKey)).delete(NativeTokenStore.accessExpiresKey);
  }

  Never offline(RequestOptions o) => throw DioException.connectionError(requestOptions: o, reason: 'offline');

  test('a saved account is signed in before GET /me is answered', () async {
    await usedBefore(expired: false);
    final answer = Completer<FakeResponse>();
    final r = run({'GET /me': (o) => answer.future});
    await r.session.bootstrap();
    expect(r.user, 'u1');
    // By itself, without another request asking for it.
    await _settle();
    expect(r.asked, ['GET /me']);
    final home = r.get('/me/home');
    await _settle();
    expect(r.asked, ['GET /me']);
    answer.complete(json(_me('u1', name: '新名字')));
    expect(await home, isNull);
    expect((r.auth as SignedIn).displayName, '新名字');
    expect(r.asked, ['GET /me', 'GET /me/home']);
    await _settle();
    final again = run({'GET /me': (o) async => offline(o)});
    await again.session.bootstrap();
    expect((again.auth as SignedIn).displayName, '新名字');
  });

  test('phone with an expired access token: exactly one POST /auth/refresh, though Home asks at once', () async {
    await usedBefore();
    final r = run({
      'POST /auth/refresh': (o) async {
        await _settle();
        return _tokens('u1');
      },
    });
    await r.session.bootstrap();
    expect(await Future.wait([r.get('/me/home'), r.get('/me/home'), r.get('/me/home')]), everyElement(isNull));
    expect(r.asked, ['POST /auth/refresh', 'GET /me/home', 'GET /me/home', 'GET /me/home']);
    expect(r.api.requests.last.headers['Authorization'], 'Bearer at-u1');
  });

  test('a token the server no longer takes: one refresh, not one for the check and one for the interceptor', () async {
    await usedBefore(expired: false);
    final r = run({
      'GET /me': (o) async => FakeResponse.error(401, 'auth.errTokenExpired'),
      'POST /auth/refresh': (o) async => _tokens('u1'),
    });
    await r.session.bootstrap();
    expect(await r.get('/me/home'), isNull);
    expect(r.asked, ['GET /me', 'POST /auth/refresh', 'GET /me/home']);
  });

  test('no connection: still signed in; the check runs again with the next request', () async {
    await usedBefore();
    var online = false;
    final r = run({'POST /auth/refresh': (o) async => online ? _tokens('u1') : offline(o)});
    await r.session.bootstrap();
    expect((await r.get('/me/home'))?.code, 'client.errNetwork');
    expect(r.user, 'u1');
    expect(r.notice, isNull);
    expect(r.c.read(accountNoticeProvider), (said: false, notice: null));
    expect(await _entries(), isNotEmpty);
    online = true;
    expect(await r.get('/me/home'), isNull);
    expect(r.asked, ['POST /auth/refresh', 'POST /auth/refresh', 'GET /me/home']);
  });

  test('5xx is not a sign-out either', () async {
    await usedBefore(expired: false);
    final r = run({'GET /me': (o) async => FakeResponse.error(500, 'common.errInternal')});
    await r.session.bootstrap();
    expect((await r.get('/me/home'))?.code, 'client.errNetwork');
    expect(r.user, 'u1');
    expect(kv.values, isNotEmpty);
  });

  test('401 and a refused refresh: signed out, SessionNotice.ended, no entry left', () async {
    await usedBefore(expired: false);
    await (await SharedPreferences.getInstance()).setString('uc_exam_draft_u1_q1', '{}');
    final r = run({
      'GET /me': (o) async => FakeResponse.error(401, 'common.errUnauthorized'),
      'POST /auth/refresh': (o) async => FakeResponse.error(401, 'auth.errSessionRevoked'),
    });
    await r.session.bootstrap();
    final waiting = r.post('/things');
    expect((await waiting)?.code, 'client.errNetwork');
    await _settle();
    expect(r.auth, isA<SignedOut>());
    expect(r.notice, SessionNotice.ended);
    expect(await _entries(), isEmpty);
    expect(kv.values, isEmpty);
    expect(r.asked, ['GET /me', 'POST /auth/refresh']);
    expect((await SharedPreferences.getInstance()).getKeys(), contains('uc_exam_draft_u1_q1'));
  });

  test("another account answers: signed in as u2, u1's entries gone, u1's waiting POST never sent", () async {
    await usedBefore();
    final answer = Completer<FakeResponse>();
    final r = run({'GET /me': (o) => answer.future}, store: _web());
    final seen = <String?>[];
    r.c.listen(authStateProvider, (_, _) => seen.add(r.user));
    await r.session.bootstrap();
    expect(r.user, 'u1');
    final waiting = r.post('/things');
    await _settle();
    answer.complete(json(_me('u2')));
    expect((await waiting)?.code, 'client.errNetwork');
    await _settle();
    expect(seen, ['u1', 'u2']);
    expect(r.asked, ['GET /me']);
    expect(await _entries(), {'uc.v1.s.page_cache.owner', 'uc.v1.s.page_cache.u2.account'});
    expect(r.c.read(pageCacheProvider).read('u1', CacheEntry.account), isNull);
    expect(await r.get('/me/home'), isNull);
  });

  test("a request made for u1 in the very moment u2 takes over is not sent as u2's", () async {
    await usedBefore();
    final r = run({'GET /me': (o) async => json(_me('u2'))}, store: _web());
    Future<AppError?>? made;
    await r.session.bootstrap();
    // Up to the very last turn before the switch.
    while (r.user == 'u1') {
      final last = r.post('/things');
      made = last;
      unawaited(last);
      await Future<void>.delayed(Duration.zero);
    }
    expect((await made)?.code, 'client.errNetwork');
    expect(r.asked, ['GET /me']);
  });

  group('leaving while the check runs', () {
    test('signing out during the check stays signed out', () async {
      await usedBefore();
      final answer = Completer<FakeResponse>();
      final r = run({'POST /auth/refresh': (o) => answer.future, 'POST /auth/logout': (o) async => const FakeResponse(204)});
      await r.session.bootstrap();
      final seen = <String?>[];
      r.c.listen(authStateProvider, (_, _) => seen.add(r.user));
      final out = r.session.logout();
      await _settle();
      answer.complete(_tokens('u1'));
      await out;
      await _settle();
      expect(r.auth, isA<SignedOut>());
      expect(seen, [null]);
      expect(r.notice, SessionNotice.signedOut);
      // The server was told with the renewed token, and nothing of it stays.
      expect(r.asked, ['POST /auth/refresh', 'POST /auth/logout']);
      expect(r.api.requests.last.headers['Authorization'], 'Bearer at-u1');
      expect(kv.values, isEmpty);
      expect(await _entries(), isEmpty);
    });

    test('a check that does not answer does not hold the sign-out up, and its answer comes too late', () async {
      await usedBefore();
      checkBeforeSignOutLimit = const Duration(milliseconds: 50);
      addTearDown(() => checkBeforeSignOutLimit = const Duration(seconds: 5));
      final answer = Completer<FakeResponse>();
      final r = run({
        'POST /auth/refresh': (o) => answer.future,
        'POST /auth/logout': (o) async => FakeResponse.error(401, 'common.errUnauthorized'),
      });
      await r.session.bootstrap();
      final waiting = r.post('/things');
      await r.session.logout();
      expect(r.auth, isA<SignedOut>());
      expect((await waiting)?.code, 'client.errNetwork');
      answer.complete(_tokens('u1'));
      await _settle();
      expect(r.auth, isA<SignedOut>());
      expect(kv.values, isEmpty);
      expect(await _entries(), isEmpty);
    });

    test('cookie web, offline: signed out at once, and the server is owed the sign-out', () async {
      await usedBefore();
      final r = run({'GET /me': (o) async => offline(o), 'POST /auth/logout': (o) async => offline(o)}, store: _web());
      await r.session.bootstrap();
      await r.session.logout().timeout(const Duration(seconds: 2));
      expect(r.auth, isA<SignedOut>());
      expect(r.notice, SessionNotice.signOutOwed);
      expect(await _entries(), isEmpty);
    });

    test('cookie web: another account answers while signing out; nobody is signed in', () async {
      await usedBefore();
      final answer = Completer<FakeResponse>();
      final r = run({'GET /me': (o) => answer.future, 'POST /auth/logout': (o) async => const FakeResponse(204)}, store: _web());
      await r.session.bootstrap();
      final seen = <String?>[];
      r.c.listen(authStateProvider, (_, _) => seen.add(r.user));
      final out = r.session.logout();
      answer.complete(json(_me('u2')));
      await out;
      expect(seen, [null]);
      expect(await _entries(), isEmpty);
    });

    test('sign out everywhere waits for the check, then goes', () async {
      await usedBefore();
      final r = run({'POST /auth/refresh': (o) async => _tokens('u1'), 'POST /auth/logout-all': (o) async => const FakeResponse(204)});
      await r.session.bootstrap();
      await r.session.logoutAll();
      expect(r.asked, ['POST /auth/refresh', 'POST /auth/logout-all']);
      expect(r.auth, isA<SignedOut>());
      expect(await _entries(), isEmpty);
    });

    test("deleting the account never deletes another one's", () async {
      await usedBefore();
      final answer = Completer<FakeResponse>();
      final r = run(
        {
          'GET /me': (o) => answer.future,
          'DELETE /me': (o) async => const FakeResponse(204),
          'POST /auth/logout-all': (o) async => const FakeResponse(204),
        },
        store: _web(),
        push: _AskingPush.new,
      );
      await r.session.bootstrap();
      final deleted = failureOf(r.session.deleteAccount());
      final everywhere = failureOf(r.session.logoutAll());
      await _settle();
      answer.complete(json(_me('u2')));
      expect((await deleted)?.code, 'client.errNetwork');
      expect((await everywhere)?.code, 'client.errNetwork');
      expect(r.user, 'u2');
      expect(r.asked, ['GET /me']);
    });

    test('proving who one is waits for the check too, on the cookie web in its turn', () async {
      await usedBefore();
      final answer = Completer<FakeResponse>();
      final r = run({
        'GET /me': (o) => answer.future,
        'POST /auth/reauth': (o) async => json({'access_expires_at': 1, 'user': _me('u1')}),
      }, store: _web());
      await r.session.bootstrap();
      final proof = r.session.reauthenticate(provider: 'sso', password: 'x');
      await _settle();
      expect(r.asked, ['GET /me']);
      answer.complete(json(_me('u1')));
      await proof;
      expect(r.asked, ['GET /me', 'POST /auth/reauth']);
      expect(r.user, 'u1');
    });
  });

  group('a check given up by a sign-out', () {
    void short() {
      checkBeforeSignOutLimit = const Duration(milliseconds: 50);
      addTearDown(() => checkBeforeSignOutLimit = const Duration(seconds: 5));
    }

    test('its refresh is cancelled, and the sign-out neither joins it nor starts another', () async {
      await usedBefore();
      short();
      final r = run({
        'POST /auth/refresh': (o) => Completer<FakeResponse>().future,
        'POST /auth/logout': (o) async => FakeResponse.error(401, 'auth.errTokenExpired'),
      });
      await r.session.bootstrap();
      await _settle();
      // Past its expiry, as after hours offline.
      await r.api.store.save(SessionTokens(accessToken: 'old', refreshToken: 'rt', accessExpiresAt: DateTime.utc(2025)));
      await r.session.logout().timeout(const Duration(seconds: 1));
      expect(r.asked, ['POST /auth/refresh', 'POST /auth/logout']);
      expect(r.api.requests.first.cancelToken?.isCancelled, isTrue);
      expect(r.auth, isA<SignedOut>());
    });

    test('cookie web: GET /me is cancelled; a 401 without a refresh does not count as signed out there', () async {
      await usedBefore();
      short();
      final r = run({
        'GET /me': (o) => Completer<FakeResponse>().future,
        'POST /auth/logout': (o) async => FakeResponse.error(401, 'common.errUnauthorized'),
      }, store: _web());
      await r.session.bootstrap();
      await r.session.logout().timeout(const Duration(seconds: 1));
      expect(r.asked, ['GET /me', 'POST /auth/logout']);
      expect(r.api.requests.first.cancelToken?.isCancelled, isTrue);
      expect(r.notice, SessionNotice.signOutOwed);
    });

    test('the sign-out fails on this device: still signed in, and the next request checks for real', () async {
      await usedBefore();
      short();
      final store = _StuckStore(kv);
      var online = false;
      final r = run({
        'POST /auth/refresh': (o) async => online ? _tokens('u1') : offline(o),
        'POST /auth/logout': (o) async => offline(o),
      }, store: store);
      await r.session.bootstrap();
      store.stuck = true;
      await expectLater(r.session.logout(), throwsStateError);
      expect(r.user, 'u1');
      store.stuck = false;
      online = true;
      expect(await r.get('/me/home'), isNull);
      expect(r.user, 'u1');
    });
  });

  test('a sign-out that fails after the session ended by itself: the way in is open', () async {
    await usedBefore();
    final store = _StuckStore(kv);
    late final _Run r;
    r = run({
      'POST /auth/refresh': (o) async => offline(o),
      'POST /auth/logout': (o) async {
        // Meanwhile somebody else signed this person out.
        r.c.read(authStateProvider.notifier).set(const SignedOut());
        store.stuck = true;
        return json({'ok': true});
      },
    }, store: store);
    await r.session.bootstrap();
    await expectLater(r.session.logout(), throwsStateError);
    expect(r.auth, isA<SignedOut>());
    expect(r.api.gate.held, isFalse);
    store.stuck = false;
    expect(await r.get('/me/home'), isNull);
  });

  test('a session that ended but could not be cleared here: the next request tries again', () async {
    await usedBefore();
    final store = _StuckStore(kv)..stuck = true;
    final r = run({'POST /auth/refresh': (o) async => FakeResponse.error(401, 'auth.errSessionRevoked')}, store: store);
    await r.session.bootstrap();
    await r.get('/me/home');
    expect(r.user, 'u1');
    store.stuck = false;
    await r.get('/me/home');
    expect(r.auth, isA<SignedOut>());
  });

  test('another account answers after the first one asked to be deleted: that clean-up is finished', () async {
    await usedBefore();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('uc.v1.g.delete_requested', 'u1');
    await prefs.setString('uc.v1.u.u1.class_reminders', '{}');
    await prefs.setString('uc.v1.u.u2.class_reminders', '{}');
    await prefs.setString('uc_exam_draft_u1_q1', '{}');
    final r = run({'GET /me': (o) async => json(_me('u2'))}, store: _web());
    await r.session.bootstrap();
    await _settle();
    expect(r.user, 'u2');
    final keys = prefs.getKeys();
    expect(keys, contains('uc.v1.u.u2.class_reminders'));
    expect(keys.where((k) => k.contains('u1') || k.contains('delete_requested')), isEmpty);
  });

  for (final (name, code, browser) in [('inside an exam browser', null, true), ('opened with an exam code', 'el1.x.y', false)]) {
    test('$name: an ordinary sign-in stores no page, and removes those of whoever was here', () async {
      await usedBefore();
      expect(await _entries(), isNotEmpty);
      final r = run({'POST /auth/login': (o) async => _tokens('u2')}, examCode: code, examBrowser: browser);
      await r.session.login(email: 'b@b.c', password: 'x');
      await _settle();
      expect(r.user, 'u2');
      expect(r.c.read(pageCacheProvider).enabled, isFalse);
      expect(await _entries(), isEmpty);
    });
  }

  group('not restored:', () {
    /// Nobody is signed in while the server has not answered.
    Future<void> expectWaits(_Run r, Completer<FakeResponse> answer) async {
      final started = r.session.bootstrap();
      await _settle();
      expect(r.auth, isA<AuthUnknown>());
      answer.complete(json(_me('u1')));
      await started;
      expect(r.user, 'u1');
    }

    test('owed sign-out', () async {
      await usedBefore();
      await (await SharedPreferences.getInstance()).setBool('uc.v1.g.sign_out_owed', true);
      final r = run({'GET /me': (o) async => json(_me('u1')), 'POST /auth/logout': (o) async => offline(o)}, store: _web());
      final seen = <String?>[];
      r.c.listen(authStateProvider, (_, _) => seen.add(r.user));
      await r.session.bootstrap();
      expect(seen, [null]);
      expect(r.asked, ['POST /auth/logout']);
      expect(await _entries(), isEmpty);
    });

    test('exam code', () async {
      await usedBefore(expired: false);
      final answer = Completer<FakeResponse>();
      final r = run({
        'GET /me': (o) => answer.future,
        'POST /seb/login': (o) async => FakeResponse.error(401, 'common.errUnauthorized'),
      }, examCode: 'el1.x.y');
      await expectWaits(r, answer);
    });

    test('exam browser', () async {
      await usedBefore(expired: false);
      final answer = Completer<FakeResponse>();
      await expectWaits(run({'GET /me': (o) => answer.future}, examBrowser: true), answer);
    });

    test('exam session', () async {
      await usedBefore(
        expired: false,
        me: _me(
          'u1',
          more: {
            'exam_session': {'activity_id': 'a1', 'course_id': 'c1', 'ends_at': 1000},
          },
        ),
      );
      expect(await _entries(), isEmpty);
      final answer = Completer<FakeResponse>();
      await expectWaits(run({'GET /me': (o) => answer.future}), answer);
    });

    test('terms not accepted', () async {
      await usedBefore(expired: false);
      final changed = run({
        'GET /me': (o) async => json(_me('u1', terms: {'version': '2', 'accepted_at': null})),
      });
      await changed.session.bootstrap();
      await _settle();
      final answer = Completer<FakeResponse>();
      await expectWaits(run({'GET /me': (o) => answer.future}), answer);
    });

    test('no saved account: a refused session is no news', () async {
      kv.values[NativeTokenStore.refreshKey] = 'rt';
      final r = run({'POST /auth/refresh': (o) async => FakeResponse.error(401, 'auth.errSessionRevoked')});
      await r.session.bootstrap();
      expect(r.auth, isA<SignedOut>());
      expect(r.notice, isNull);
    });
  });

  test('an exam-only session that answers for the saved account leaves no copy', () async {
    await usedBefore(expired: false);
    final r = run({
      'GET /me': (o) async => json(
        _me(
          'u1',
          more: {
            'exam_session': {'activity_id': 'a1', 'course_id': 'c1', 'ends_at': 1000},
          },
        ),
      ),
    });
    await r.session.bootstrap();
    await r.get('/me/home');
    await _settle();
    expect((r.auth as SignedIn).examSession, isNotNull);
    expect(await _entries(), isEmpty);
  });

  test('PATCH /me renews the copy', () async {
    await usedBefore(expired: false);
    final r = run({'GET /me': (o) async => json(_me('u1')), 'PATCH /me': (o) async => json(_me('u1', name: '改名'))});
    await r.session.bootstrap();
    await r.session.updateMe(displayName: '改名');
    expect(r.c.read(pageCacheProvider).read('u1', CacheEntry.account)?.data['display_name'], '改名');
  });

  testWidgets('the site notice comes with the check; GET /status is asked only when it fails, and does not wait', (tester) async {
    await tester.runAsync(() => usedBefore(expired: false));
    final answer = Completer<FakeResponse>();
    final api = FakeApi({
      'GET /me': (o) => answer.future,
      'GET /status': (o) async => json({'notice': null}),
    }, store: NativeTokenStore(kv));
    await bootApp(tester, api, settle: false);
    expect(api.calls('GET', '/status'), isEmpty);
    answer.complete(FakeResponse.error(503, 'common.errUnavailable'));
    await pumpFrames(tester);
    expect(api.calls('GET', '/status'), hasLength(1));
    // Automatic retries of the pages.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));
  });

  testWidgets('changed terms in the answer lead to /consent', (tester) async {
    await tester.runAsync(() => usedBefore(expired: false));
    final answer = Completer<FakeResponse>();
    final api = FakeApi({'GET /me': (o) => answer.future}, store: NativeTokenStore(kv));
    final c = await bootApp(tester, api, settle: false);
    expect(currentPath(c), '/home');
    answer.complete(json(_me('u1', terms: {'version': '2', 'accepted_at': null})));
    await tester.pumpAndSettle();
    expect(currentPath(c), startsWith('/consent'));
  });
}
