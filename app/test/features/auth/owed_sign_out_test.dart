import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart' show DioException;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages — the storage itself, as another tab writes it or as it fails.
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:unicou_app/core/auth/auth_state.dart';
import 'package:unicou_app/core/auth/session.dart';
import 'package:unicou_app/core/network/token_store.dart';
import 'package:unicou_app/core/network/token_stores.dart';
import 'package:unicou_app/core/push/push_service.dart';

import '../../helpers/fake_api.dart';

/// One browser on a shared computer: the cookies the server set, kept across reloads and shared by its tabs.
class Browser {
  /// The session each cookie names; null = the browser holds no such cookie.
  String? access, refresh;

  /// The sessions the server still accepts, and whose they are.
  final live = <String, String>{};
  int _signIns = 0;

  /// Answers in place of the server for a request of this key (`POST /auth/logout`).
  final failing = <String, FakeResponse>{};

  /// Holds the answer to a sign-in back until it completes.
  Completer<void>? slowSignIn;
  bool online = true;

  void signedIn(String user) => access = refresh = _start(user);

  String _start(String user) {
    final id = 's${++_signIns}';
    live[id] = user;
    return id;
  }

  FakeResponse _refused() => FakeResponse.error(401, access == null ? 'common.errUnauthorized' : 'auth.errSessionRevoked');

  Future<FakeResponse> _answer(RequestOptions o, FakeResponse Function() answer) async {
    if (!online) throw DioException.connectionError(requestOptions: o, reason: 'offline');
    return failing['${o.method} ${o.path}'] ?? answer();
  }

  Map<String, dynamic> _session(String id) => {'access_expires_at': 1, 'user': meJson(id: live[id]!)};

  late final Routes _routes = {
    'GET /me': (o) => _answer(o, () => live.containsKey(access) ? json(meJson(id: live[access]!)) : _refused()),
    'POST /auth/refresh': (o) => _answer(o, () {
      if (!live.containsKey(refresh)) return FakeResponse.error(401, 'auth.errSessionRevoked');
      access = refresh;
      return json(_session(refresh!));
    }),
    'POST /auth/logout': (o) => _answer(o, () {
      if (!live.containsKey(access)) return _refused();
      live.remove(access);
      access = refresh = null;
      return const FakeResponse(204);
    }),
    'POST /auth/login': (o) async {
      await slowSignIn?.future;
      return _answer(o, () {
        access = refresh = _start(bodyOf(o)['email'] as String);
        return json(_session(access!));
      });
    },
    'POST /seb/login': (o) => _answer(o, () {
      access = refresh = _start(bodyOf(o)['code'] as String);
      return json(_session(access!));
    }),
  };

  /// Loads the page: a new run of the App, which remembers only what the browser stored.
  Tab open({TokenStore? store, String? examCode, PushService Function(Ref)? push}) {
    final api = FakeApi(_routes, store: store ?? WebTokenStore(sameOrigin: false, readCookieHints: () => ''));
    final c = ProviderContainer(
      overrides: [
        ...api.overrides(),
        examLoginCodeProvider.overrideWithValue(examCode),
        if (push != null) pushServiceProvider.overrideWith(push),
      ],
    );
    addTearDown(c.dispose);
    return Tab(api, c);
  }
}

class Tab {
  Tab(this.api, this.c);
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
}

/// Taking this browser off the account's notifications gets no answer on a bad connection.
class _HangingPush extends PushService {
  _HangingPush(super.ref);
  @override
  Future<void> unregister() => Completer<void>().future;
}

/// Storage that cannot be used (a private window, a blocked site).
class _NoStorage extends SharedPreferencesStorePlatform {
  @override
  Future<bool> clear() => throw StateError('storage');
  @override
  Future<Map<String, Object>> getAll() => throw StateError('storage');
  @override
  Future<bool> remove(String key) => throw StateError('storage');
  @override
  Future<bool> setValue(String valueType, String key, Object value) => throw StateError('storage');
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late Browser browser;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    browser = Browser()..signedIn('anna');
  });

  Future<Set<String>> stored() async => (await SharedPreferences.getInstance()).getKeys();

  /// Anna's tab, signed out while the server cannot be reached.
  Future<Tab> signedOutOffline() async {
    final tab = browser.open();
    await tab.session.bootstrap();
    expect(tab.user, 'anna');
    browser.online = false;
    await tab.session.logout();
    expect(tab.auth, isA<SignedOut>());
    return tab;
  }

  test('a sign-out that reached the server owes nothing', () async {
    final tab = browser.open();
    await tab.session.bootstrap();
    await tab.session.logout();
    expect(tab.notice, SessionNotice.signedOut);
    expect(await stored(), isEmpty);
    expect(browser.live, isEmpty);
  });

  test('signed out offline, reloaded offline: still signed out, and nothing asks for the account', () async {
    await signedOutOffline();
    final again = browser.open();
    await again.session.bootstrap();
    expect(again.auth, isA<SignedOut>());
    expect(again.asked, ['POST /auth/logout']);
    expect(browser.live, isNotEmpty);
  });

  test('signed out offline, reloaded online: the sign-out is sent, and the old session is never asked who it is', () async {
    await signedOutOffline();
    browser.online = true;
    final again = browser.open();
    await again.session.bootstrap();
    expect(again.auth, isA<SignedOut>());
    expect(again.asked, ['POST /auth/logout']);
    expect(browser.live, isEmpty);
    expect(await stored(), isEmpty);
  });

  test('the access cookie ran out meanwhile: it is renewed to end the session, not taken as "already gone"', () async {
    await signedOutOffline();
    browser
      ..online = true
      ..access = null;
    final again = browser.open();
    await again.session.bootstrap();
    expect(again.auth, isA<SignedOut>());
    expect(again.asked, ['POST /auth/logout', 'POST /auth/refresh', 'POST /auth/logout']);
    expect(browser.live, isEmpty);
    expect(await stored(), isEmpty);
  });

  test('the access cookie ran out and the renewal fails: still owed', () async {
    await signedOutOffline();
    browser
      ..online = true
      ..access = null
      ..failing['POST /auth/refresh'] = FakeResponse.error(500, 'common.errInternal');
    final again = browser.open();
    await again.session.bootstrap();
    expect(again.auth, isA<SignedOut>());
    browser.failing.clear();
    final third = browser.open();
    await third.session.bootstrap();
    expect(third.auth, isA<SignedOut>());
    expect(browser.live, isEmpty);
  });

  test('the session is already gone (401): nothing is owed any more', () async {
    await signedOutOffline();
    browser
      ..online = true
      ..live.clear();
    final again = browser.open();
    await again.session.bootstrap();
    expect(again.auth, isA<SignedOut>());
    expect(await stored(), isEmpty);
  });

  test('reloaded before the sign-out got anywhere: owed from the moment it was pressed', () async {
    final tab = browser.open(push: _HangingPush.new);
    await tab.session.bootstrap();
    unawaited(tab.session.logout());
    await pumpEventQueue();
    final again = browser.open();
    await again.session.bootstrap();
    expect(again.auth, isA<SignedOut>());
    expect(again.asked, ['POST /auth/logout']);
    expect(browser.live, isEmpty);
  });

  test('refused by a server in trouble: owed like one that never arrived', () async {
    final tab = browser.open();
    await tab.session.bootstrap();
    browser.failing['POST /auth/logout'] = FakeResponse.error(503, 'common.errUnavailable');
    await tab.session.logout();
    browser.failing.clear();
    final again = browser.open();
    await again.session.bootstrap();
    expect(again.auth, isA<SignedOut>());
    expect(browser.live, isEmpty);
  });

  test('the next person signs in: the old session ends first, theirs stays', () async {
    final tab = await signedOutOffline();
    browser.online = true;
    tab.api.requests.clear();
    await tab.session.login(email: 'ben', password: 'pw');
    expect(tab.user, 'ben');
    expect(tab.asked, ['POST /auth/logout', 'POST /auth/login']);
    expect(browser.live.values, ['ben']);
    final again = browser.open();
    await again.session.bootstrap();
    expect(again.user, 'ben');
  });

  test('the next person signs in while the sign-out still fails: they get in, and it is not owed any more', () async {
    final tab = await signedOutOffline();
    browser
      ..online = true
      ..failing['POST /auth/logout'] = FakeResponse.error(503, 'common.errUnavailable');
    await tab.session.login(email: 'ben', password: 'pw');
    expect(tab.user, 'ben');
    browser.failing.clear();
    final again = browser.open();
    await again.session.bootstrap();
    expect(again.user, 'ben');
  });

  test('a sign-in that fails leaves the sign-out owed', () async {
    final tab = await signedOutOffline();
    await failureOf(tab.session.login(email: 'ben', password: 'pw'));
    browser.online = true;
    final again = browser.open();
    await again.session.bootstrap();
    expect(again.auth, isA<SignedOut>());
    expect(browser.live, isEmpty);
  });

  test('opened by an exam link with a sign-in code: the old session ends, the exam one stays', () async {
    await signedOutOffline();
    browser.online = true;
    final exam = browser.open(examCode: 'ben');
    await exam.session.bootstrap();
    expect(exam.user, 'ben');
    expect(exam.asked, ['POST /auth/logout', 'POST /seb/login']);
    expect(browser.live.values, ['ben']);
    expect(await stored(), isEmpty);
  });

  test('a school sign-in, which comes back with its cookies set, waits until the old session has ended', () async {
    final tab = await signedOutOffline();
    expect((await failureOf(tab.session.beforeSignInElsewhere()))?.code, 'common.errUnavailable');
    browser.online = true;
    await tab.session.beforeSignInElsewhere();
    expect(browser.live, isEmpty);
    // Back from the school's page.
    browser.signedIn('ben');
    final back = browser.open();
    await back.session.bootstrap();
    expect(back.user, 'ben');
  });

  test('says that the sign-out is not finished, and then that it is', () async {
    final tab = await signedOutOffline();
    expect(tab.notice, SessionNotice.signOutOwed);
    browser.online = true;
    await tab.session.finishSignOut();
    expect(tab.notice, SessionNotice.signedOut);
    expect(browser.live, isEmpty);
  });

  test('nothing is asked on the connection or a resume when nothing is owed', () async {
    final tab = browser.open();
    await tab.session.bootstrap();
    tab.api.requests.clear();
    await tab.session.finishSignOut();
    expect(tab.asked, isEmpty);
    expect(tab.user, 'anna');
  });

  for (final (moment, happens) in [
    ('the connection is back', (Tab tab) => tab.api.connectivity.add([ConnectivityResult.wifi])),
    (
      'the page is shown again',
      (Tab _) => binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed),
    ),
  ]) {
    test('sent when $moment', () async {
      final tab = await signedOutOffline();
      tab.c.listen(owedSignOutProvider, (_, _) {});
      browser.online = true;
      happens(tab);
      await pumpEventQueue(times: 100);
      expect(browser.live, isEmpty);
      expect(await stored(), isEmpty);
      expect(tab.auth, isA<SignedOut>());
    });
  }

  test('another tab of the same browser is signed out too, connection or not', () async {
    final other = browser.open();
    await other.session.bootstrap();
    await signedOutOffline();
    expect(other.user, 'anna');
    await other.session.finishSignOut();
    expect(other.auth, isA<SignedOut>());
    expect(other.notice, SessionNotice.signOutOwed);
  });

  test('a new sign-in in another tab is not ended by this one', () async {
    final tab = await signedOutOffline();
    // The other tab: ben's cookies, and the note gone from the storage both share.
    browser
      ..online = true
      ..signedIn('ben');
    await SharedPreferencesStorePlatform.instance.remove('flutter.uc.v1.g.sign_out_owed');
    tab.api.requests.clear();
    await tab.session.finishSignOut();
    expect(tab.asked, isEmpty);
    expect(browser.live.values, contains('ben'));
  });

  test('a retry that comes due while someone signs in does not end their session', () async {
    final tab = await signedOutOffline();
    browser
      ..online = true
      ..failing['POST /auth/logout'] = FakeResponse.error(503, 'common.errUnavailable')
      ..slowSignIn = Completer();
    final signIn = tab.session.login(email: 'ben', password: 'pw');
    await pumpEventQueue();
    browser.failing.clear();
    final retry = tab.session.finishSignOut();
    await pumpEventQueue();
    browser.slowSignIn!.complete();
    await signIn;
    await retry;
    expect(tab.user, 'ben');
    expect(tab.asked.where((r) => r == 'POST /auth/logout'), hasLength(2), reason: 'the one offline and the one before the sign-in');
    expect(browser.live.values, contains('ben'));
  });

  test('without storage nothing can be owed: signed out here, as ever', () async {
    final tab = browser.open();
    await tab.session.bootstrap();
    SharedPreferencesStorePlatform.instance = _NoStorage();
    browser.online = false;
    await tab.session.logout();
    expect(tab.auth, isA<SignedOut>());
    expect(tab.notice, SessionNotice.signedOut);
  });

  testWidgets('the sign-in page says it, and forgets the page the last person was on', (tester) async {
    final api = FakeApi({}, store: WebTokenStore(sameOrigin: true, readCookieHints: () => ''));
    final c = await bootApp(tester, api, location: '/login');
    c.read(sessionNoticeProvider.notifier).show(SessionNotice.signOutOwed);
    c.read(authStateProvider.notifier).set(const SignedIn(userId: 'anna', role: GlobalRole.student, displayName: 'A'));
    await tester.pumpAndSettle();
    c.read(sessionNoticeProvider.notifier).show(SessionNotice.signOutOwed);
    c.read(authStateProvider.notifier).set(const SignedOut());
    await tester.pumpAndSettle();
    expect(currentPath(c), '/login');
    expect(find.textContaining('尚未通知伺服器'), findsOneWidget);
  });

  for (final (name, store) in [('bearer', MemoryTokenStore.new), ('native', () => NativeTokenStore(_Kv()))]) {
    test('$name: the tokens are gone with the sign-out, so nothing is owed', () async {
      final kept = store();
      await kept.save(const SessionTokens(accessToken: 'at', refreshToken: 'rt'));
      final tab = browser.open(store: kept);
      tab.c.read(authStateProvider.notifier).set(const SignedIn(userId: 'anna', role: GlobalRole.student, displayName: 'A'));
      browser.online = false;
      await tab.session.logout();
      expect(tab.auth, isA<SignedOut>());
      expect(tab.notice, SessionNotice.signedOut);
      expect(await stored(), isEmpty);
      expect(tab.asked, ['POST /auth/logout']);
      await tab.session.bootstrap();
      expect(tab.auth, isA<SignedOut>());
      expect(tab.asked, ['POST /auth/logout']);
    });
  }
}

class _Kv implements SecureKeyValue {
  final _values = <String, String>{};
  @override
  Future<String?> read(String key) async => _values[key];
  @override
  Future<void> write(String key, String value) async => _values[key] = value;
  @override
  Future<void> delete(String key) async => _values.remove(key);
}
