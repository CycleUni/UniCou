import 'dart:async';

import 'package:dio/dio.dart';

import '../token_store.dart';

/// 401 `auth.errTokenExpired` (or `common.errUnauthorized` with a session held) → one refresh shared by every concurrent caller → replay the request once
/// (SDD §16.6). A failed refresh clears the store and reports [onSessionEnded].
///
/// Ahead of time too, for bearer clients (native): a request that leaves with a token already past its
/// expiry (the App back from the background) first waits for that same single refresh, so the screens reloading at
/// once cost one refresh instead of one 401 and one replay each. Cookie web cannot see its expiry and keeps the 401 path.
/// Must sit before AuthInterceptor, which then sends the new token.
class RefreshInterceptor extends Interceptor {
  RefreshInterceptor({required this.store, required this.refresh, required this.retry, this.onSessionEnded, DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final TokenStore store;

  /// The refresh call itself, on a Dio without this interceptor. Shared with the session's own check (`ApiClient.refreshSession`).
  final Future<SessionTokens?> Function() refresh;

  /// Replays the original request (the full client, so auth headers are re-applied).
  final Future<Response<dynamic>> Function(RequestOptions) retry;
  final void Function()? onSessionEnded;
  final DateTime Function() _clock;

  Future<bool>? _inflight;

  /// The token a refresh ahead of time was last tried for: at most one try per token, so a server whose expiry the
  /// local clock disagrees with costs one extra refresh, not one per request.
  ///
  /// The early refresh is only an optimisation; the 401 path in [onError] is the safety net. Consequences, pinned by
  /// `refresh_test.dart`:
  ///  - The early try fails on the network (offline, timeout, 5xx): the error is swallowed and the request goes out
  ///    with the expired token. The server answers 401 `auth.errTokenExpired`, [onError] refreshes (a fresh single
  ///    flight, the early one is over) and replays once. The session is NOT reported ended by a network failure.
  ///  - The early try is spent for that token even though it failed: the next request carrying the same token does not
  ///    try early again (it would only repeat the failed call) and takes the 401 path directly.
  ///  - An early try the server refuses (revoked refresh token) clears the store and reports [onSessionEnded] at once.
  ///  - A new token (a refresh succeeded, or a sign-in) resets this by being a different string.
  String? _earlyFor;

  /// Set on a request that must not start a refresh here: a replay, or the session's own check, which does its own.
  static const noRefresh = 'refreshRetried';

  /// Expiries before this are placeholders (a missing or fake expiry), not a real token's.
  static final _plausible = DateTime.utc(2024);

  Future<bool> _refreshOnce() {
    return _inflight ??= () async {
      try {
        final ok = await refresh() != null;
        if (!ok) {
          await store.clear();
          onSessionEnded?.call();
        }
        return ok;
      } finally {
        // Let the next expiry trigger a fresh refresh.
        scheduleMicrotask(() => _inflight = null);
      }
    }();
  }

  @override
  Future<void> onRequest(RequestOptions options, RequestInterceptorHandler handler) async {
    final token = store.accessToken;
    final exp = store.accessExpiresAt;
    if (store.clientKind != ClientKind.web &&
        token != null &&
        exp != null &&
        exp.isAfter(_plausible) &&
        !exp.isAfter(_clock()) &&
        options.path != '/auth/refresh' &&
        options.extra[noRefresh] != true) {
      try {
        if (token != _earlyFor) {
          _earlyFor = token;
          await _refreshOnce();
        } else {
          // The refresh for this token is already under way (several screens reloading at once): wait for it.
          await _inflight;
        }
      } on Object {
        // An outage or a network error: send the request as it is; the 401 path still applies.
      }
    }
    handler.next(options);
  }

  @override
  Future<void> onError(DioException err, ErrorInterceptorHandler handler) async {
    final res = err.response;
    final data = res?.data;
    final code = data is Map && data['error'] is Map ? (data['error'] as Map)['code'] : null;
    // `common.errUnauthorized` while this run holds a session is a session the server no longer accepts:
    // on cookie web the browser dropped `__Host-uc_at` at expiry; on any client the session was revoked or
    // the account is gone. Try one refresh like an expiry; if that fails the session ends and the app goes to
    // sign-in, instead of every page saying "please sign in" with only a retry that cannot work. A visitor
    // who never signed in (no accessExpiresAt) is not told their session ended.
    final rejected = code == 'common.errUnauthorized' && (store.accessExpiresAt != null || store.accessToken != null);
    final expired = res?.statusCode == 401 && (code == 'auth.errTokenExpired' || rejected);
    if (!expired || err.requestOptions.extra[noRefresh] == true || err.requestOptions.path == '/auth/refresh') {
      return handler.next(err);
    }
    try {
      if (!await _refreshOnce()) return handler.next(err);
      err.requestOptions.extra[noRefresh] = true;
      handler.resolve(await retry(err.requestOptions));
    } on DioException catch (e) {
      handler.next(e);
    }
  }
}
