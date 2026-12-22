import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/core/network/api_client.dart';
import 'package:unicou_app/core/network/token_store.dart';
import 'package:unicou_app/core/network/token_stores.dart';

import '../../helpers/fake_adapter.dart';

void main() {
  test('concurrent 401 auth.errTokenExpired share ONE refresh, then every request is replayed', () async {
    var refreshes = 0;
    final a = FakeAdapter((o) async {
      if (o.path == '/auth/refresh') {
        refreshes++;
        await Future<void>.delayed(const Duration(milliseconds: 20));
        return const FakeResponse(200, {'access_token': 'new', 'refresh_token': 'r2', 'access_expires_at': 1});
      }
      return o.headers['Authorization'] == 'Bearer new'
          ? const FakeResponse(200, {'ok': true})
          : FakeResponse.error(401, 'auth.errTokenExpired');
    });
    final store = MemoryTokenStore();
    await store.save(const SessionTokens(accessToken: 'old', refreshToken: 'r1'));
    final c = ApiClient(baseUrl: 'https://x/api/v1', store: store, adapter: a);
    final results = await Future.wait([for (var i = 0; i < 3; i++) c.dio.get<Map<String, dynamic>>('/me')]);
    expect(results.every((r) => r.data?['ok'] == true), isTrue);
    expect(refreshes, 1);
    expect(a.requests.where((r) => r.path == '/auth/refresh').single.data, {'refresh_token': 'r1'});
  });

  test('a revoked session clears the store and reports it; the original error surfaces', () async {
    var ended = 0;
    final a = FakeAdapter(
      (o) async =>
          o.path == '/auth/refresh' ? FakeResponse.error(401, 'auth.errSessionRevoked') : FakeResponse.error(401, 'auth.errTokenExpired'),
    );
    final store = MemoryTokenStore();
    await store.save(const SessionTokens(accessToken: 'old', refreshToken: 'r1'));
    final c = ApiClient(baseUrl: 'https://x/api/v1', store: store, adapter: a, onSessionEnded: () => ended++);
    final e = await failureOf(c.dio.get<dynamic>('/me'));
    expect(e?.code, 'auth.errTokenExpired');
    expect(store.accessToken, isNull);
    expect(await store.mayHaveSession(), isFalse);
    expect(ended, 1);
  });

  test('our own outage during refresh (503) does not log the user out', () async {
    final a = FakeAdapter(
      (o) async =>
          o.path == '/auth/refresh' ? FakeResponse.error(503, 'common.errUnavailable') : FakeResponse.error(401, 'auth.errTokenExpired'),
    );
    final store = MemoryTokenStore();
    await store.save(const SessionTokens(accessToken: 'old', refreshToken: 'r1'));
    final c = ApiClient(baseUrl: 'https://x/api/v1', store: store, adapter: a);
    final e = await failureOf(c.dio.get<dynamic>('/me'));
    expect(e?.code, 'common.errUnavailable');
    expect(await store.mayHaveSession(), isTrue);
  });

  test('other 401s (e.g. revoked) are not retried, and a replay is attempted only once', () async {
    var calls = 0;
    final a = FakeAdapter((o) async {
      if (o.path == '/auth/refresh') return const FakeResponse(200, {'access_token': 'new'});
      calls++;
      return FakeResponse.error(401, o.path == '/a' ? 'auth.errSessionRevoked' : 'auth.errTokenExpired');
    });
    final store = MemoryTokenStore();
    await store.save(const SessionTokens(accessToken: 'old', refreshToken: 'r1'));
    final c = ApiClient(baseUrl: 'https://x/api/v1', store: store, adapter: a);
    await failureOf(c.dio.get<dynamic>('/a'));
    expect(calls, 1);
    calls = 0;
    await failureOf(c.dio.get<dynamic>('/b'));
    expect(calls, 2); // original + exactly one replay
  });

  test('cookie web refresh sends an empty JSON object (the cookie carries the token)', () async {
    final a = FakeAdapter(
      (o) async => o.path == '/auth/refresh'
          ? const FakeResponse(200, {'access_expires_at': 99})
          : (o.extra['refreshRetried'] == true ? const FakeResponse(200, {}) : FakeResponse.error(401, 'auth.errTokenExpired')),
    );
    final store = WebTokenStore(sameOrigin: false, readCookieHints: () => '');
    await ApiClient(baseUrl: 'https://x/api/v1', store: store, adapter: a).dio.get<dynamic>('/me');
    expect(a.requests.firstWhere((r) => r.path == '/auth/refresh').data, isEmpty);
    expect(store.accessExpiresAt, DateTime.fromMillisecondsSinceEpoch(99));
  });

  test('cookie web: an expired access cookie (browser dropped it → common.errUnauthorized) refreshes and replays', () async {
    final a = FakeAdapter(
      (o) async => o.path == '/auth/refresh'
          ? const FakeResponse(200, {'access_expires_at': 99})
          : (o.extra['refreshRetried'] == true ? const FakeResponse(200, {'ok': true}) : FakeResponse.error(401, 'common.errUnauthorized')),
    );
    final store = WebTokenStore(sameOrigin: false, readCookieHints: () => '');
    // Signed in during this run (sign-in / refresh recorded an expiry).
    await store.save(SessionTokens(accessExpiresAt: DateTime.fromMillisecondsSinceEpoch(1)));
    final res = await ApiClient(baseUrl: 'https://x/api/v1', store: store, adapter: a).dio.get<dynamic>('/me/home');
    expect(res.data, {'ok': true});
    expect(a.requests.where((r) => r.path == '/auth/refresh'), hasLength(1));
  });

  test('cookie web: common.errUnauthorized without a session this run is not refreshed (no false "signed out")', () async {
    var ended = false;
    final a = FakeAdapter((o) async => FakeResponse.error(401, 'common.errUnauthorized'));
    final store = WebTokenStore(sameOrigin: false, readCookieHints: () => '');
    final e = await failureOf(
      ApiClient(baseUrl: 'https://x/api/v1', store: store, adapter: a, onSessionEnded: () => ended = true).dio.get<dynamic>('/me'),
    );
    expect(e?.code, 'common.errUnauthorized');
    expect(a.requests.where((r) => r.path == '/auth/refresh'), isEmpty);
    expect(ended, isFalse);
  });

  test('native: a session the server no longer accepts (common.errUnauthorized) ends after a failed refresh', () async {
    var ended = 0;
    final a = FakeAdapter(
      (o) async =>
          o.path == '/auth/refresh' ? FakeResponse.error(401, 'auth.errSessionRevoked') : FakeResponse.error(401, 'common.errUnauthorized'),
    );
    final store = MemoryTokenStore();
    await store.save(const SessionTokens(accessToken: 'old', refreshToken: 'r1'));
    final c = ApiClient(baseUrl: 'https://x/api/v1', store: store, adapter: a, onSessionEnded: () => ended++);
    await failureOf(c.dio.get<dynamic>('/courses/c1/assignments'));
    expect(a.requests.where((r) => r.path == '/auth/refresh'), hasLength(1));
    expect(ended, 1); // the app goes to sign-in instead of "please sign in" + retry on every page
    expect(await store.mayHaveSession(), isFalse);
  });

  test('bearer: a request with an expired token refreshes first (one refresh for many), then goes out with the new token', () async {
    final now = DateTime(2030, 1, 1, 9);
    var refreshes = 0;
    final a = FakeAdapter((o) async {
      if (o.path == '/auth/refresh') {
        refreshes++;
        await Future<void>.delayed(const Duration(milliseconds: 20));
        final exp = now.add(const Duration(hours: 1)).millisecondsSinceEpoch;
        return FakeResponse(200, {'access_token': 'new', 'refresh_token': 'r2', 'access_expires_at': exp});
      }
      final fresh = o.headers['Authorization'] == 'Bearer new';
      return fresh ? const FakeResponse(200, {'ok': true}) : FakeResponse.error(401, 'auth.errTokenExpired');
    });
    final store = MemoryTokenStore();
    await store.save(SessionTokens(accessToken: 'old', refreshToken: 'r1', accessExpiresAt: now.subtract(const Duration(minutes: 5))));
    final c = ApiClient(baseUrl: 'https://x/api/v1', store: store, adapter: a, clock: () => now);
    final results = await Future.wait([for (var i = 0; i < 3; i++) c.dio.get<Map<String, dynamic>>('/x')]);
    expect(results.every((r) => r.data?['ok'] == true), isTrue);
    expect(refreshes, 1);
    // No request went out with the expired token.
    expect(a.requests.where((r) => r.path == '/x').map((r) => r.headers['Authorization']).toSet(), {'Bearer new'});
  });

  test('a transient 503 on refresh is retried automatically and the session carries on', () async {
    var refreshes = 0;
    final a = FakeAdapter((o) async {
      if (o.path == '/auth/refresh') {
        refreshes++;
        return refreshes < 3
            ? FakeResponse.error(503, 'common.errUnavailable', extra: {'reason': 'uniauth_stale'})
            : const FakeResponse(200, {'access_token': 'new', 'refresh_token': 'r2', 'access_expires_at': 1});
      }
      return FakeResponse.error(401, 'auth.errTokenExpired');
    });
    final store = MemoryTokenStore();
    await store.save(const SessionTokens(accessToken: 'old', refreshToken: 'r1'));
    final c = ApiClient(baseUrl: 'https://x/api/v1', store: store, adapter: a);
    final t = await c.refreshSession();
    expect(t?.accessToken, 'new');
    expect(refreshes, 3);
  });

  test('a definite UniAuth refusal (503 uniauth_refused) is not retried', () async {
    var refreshes = 0;
    final a = FakeAdapter((o) async {
      refreshes++;
      return FakeResponse.error(503, 'common.errUnavailable', extra: {'reason': 'uniauth_refused'});
    });
    final store = MemoryTokenStore();
    await store.save(const SessionTokens(accessToken: 'old', refreshToken: 'r1'));
    final c = ApiClient(baseUrl: 'https://x/api/v1', store: store, adapter: a);
    final e = await failureOf(c.refreshSession());
    expect(e?.code, 'common.errUnavailable');
    expect(refreshes, 1);
    expect(await store.mayHaveSession(), isTrue);
  });

  group('early refresh is tried once per expired token', () {
    final now = DateTime(2030, 1, 1, 9);
    final expired = SessionTokens(accessToken: 'old', refreshToken: 'r1', accessExpiresAt: now.subtract(const Duration(minutes: 5)));

    test('network error on the early refresh: the request goes out as it is and the 401 path refreshes and replays', () async {
      var refreshes = 0;
      final a = FakeAdapter((o) async {
        if (o.path == '/auth/refresh') {
          refreshes++;
          if (refreshes == 1) {
            throw DioException.connectionError(requestOptions: o, reason: 'offline');
          }
          final exp = now.add(const Duration(hours: 1)).millisecondsSinceEpoch;
          return FakeResponse(200, {'access_token': 'new', 'refresh_token': 'r2', 'access_expires_at': exp});
        }
        return o.headers['Authorization'] == 'Bearer new'
            ? const FakeResponse(200, {'ok': true})
            : FakeResponse.error(401, 'auth.errTokenExpired');
      });
      final store = MemoryTokenStore();
      await store.save(expired);
      var ended = 0;
      final c = ApiClient(baseUrl: 'https://x/api/v1', store: store, adapter: a, clock: () => now, onSessionEnded: () => ended++);
      final res = await c.dio.get<Map<String, dynamic>>('/x');
      expect(res.data?['ok'], isTrue);
      // Early try (failed on the network) + the one the 401 triggered; the session was never reported ended.
      expect(refreshes, 2);
      expect(ended, 0);
      // The request went out twice: once expired (401), once replayed with the new token.
      expect(a.requests.where((r) => r.path == '/x'), hasLength(2));
      expect(a.requests.where((r) => r.path == '/x').last.headers['Authorization'], 'Bearer new');
    });

    test('the same expired token is not early-refreshed again by the next request (the 401 path takes over)', () async {
      var refreshes = 0;
      final a = FakeAdapter((o) async {
        if (o.path == '/auth/refresh') {
          refreshes++;
          throw DioException.connectionError(requestOptions: o, reason: 'offline');
        }
        return FakeResponse.error(401, 'auth.errTokenExpired');
      });
      final store = MemoryTokenStore();
      await store.save(expired);
      final c = ApiClient(baseUrl: 'https://x/api/v1', store: store, adapter: a, clock: () => now);
      await failureOf(c.dio.get<Object?>('/x'));
      expect(refreshes, 2, reason: 'one early try, one from the 401');
      await failureOf(c.dio.get<Object?>('/x'));
      // The second request skips the early try (already tried for this token); only its own 401 refreshes.
      expect(refreshes, 3);
    });
  });
}
