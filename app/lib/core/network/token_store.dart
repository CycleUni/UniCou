import 'package:dio/dio.dart';

import '../errors/app_error.dart';
import 'retry_policy.dart';

/// How a client authenticates (SDD §6.2, §16.6). Sent as `client` on sign-in.
enum ClientKind {
  web('web'),
  native('native');

  const ClientKind(this.wire);
  final String wire;
}

/// What a sign-in / refresh response hands back.
class SessionTokens {
  const SessionTokens({this.accessToken, this.refreshToken, this.accessExpiresAt, this.user});

  factory SessionTokens.fromJson(Map<String, dynamic> j) => SessionTokens(
    accessToken: j['access_token'] as String?,
    refreshToken: j['refresh_token'] as String?,
    accessExpiresAt: j['access_expires_at'] is int ? DateTime.fromMillisecondsSinceEpoch(j['access_expires_at'] as int) : null,
    user: j['user'] is Map ? (j['user'] as Map).cast<String, dynamic>() : null,
  );

  final String? accessToken;
  final String? refreshToken;
  final DateTime? accessExpiresAt;

  /// The account, as `GET /me` answers it: sign-in and refresh responses carry it, so app start needs no `/me`.
  final Map<String, dynamic>? user;
}

/// Where credentials live. Three implementations (SDD §16.6):
///  - cookie web: nothing in Dart — HttpOnly cookies on the API host;
///  - the demo and tests: access + refresh in memory only;
///  - native: access and refresh in the platform keystore (a cold start within the access token's hour needs no refresh).
abstract class TokenStore {
  ClientKind get clientKind;

  /// Bearer access token, or null when the browser's cookies authenticate.
  String? get accessToken;

  DateTime? get accessExpiresAt;

  Future<void> save(SessionTokens tokens);

  /// One refresh round trip on [raw] (a Dio without the refresh interceptor). Returns null when the
  /// session is gone (revoked / expired), else what the server answered (already stored). An answer that comes after a
  /// sign-out or a new sign-in is about a session this store no longer holds: it stores nothing and fails like the network.
  Future<SessionTokens?> refresh(Dio raw);

  /// Cheap pre-check for app start: could a session exist at all?
  Future<bool> mayHaveSession();

  Future<void> clear();
}

/// Keeps the answer of a refresh from reaching a store that was cleared or given another session meanwhile.
mixin LateRefresh implements TokenStore {
  int _changes = 0;

  /// To be called first thing by [save] and [clear]; the answer tells whether this is still the latest change.
  bool Function() changing() {
    final mine = ++_changes;
    return () => mine == _changes;
  }

  /// Runs [ask] and stores its answer, unless the store changed while it was out.
  Future<SessionTokens?> storeRefreshed(Future<SessionTokens?> Function() ask) async {
    final before = _changes;
    final t = await ask();
    if (before != _changes) {
      throw DioException.connectionError(
        requestOptions: RequestOptions(path: '/auth/refresh'),
        reason: 'the session changed',
        error: const AppError.network(),
      );
    }
    if (t != null) await save(t);
    return t;
  }
}

/// Waits before trying a refresh again after a 503 (UniAuth or the database waking up). Tests shorten them.
List<Duration> refreshRetryDelays = const [Duration(seconds: 1), Duration(seconds: 3)];

/// Shared refresh call: the cookie channel sends `{}` (an empty body with a JSON content type was once
/// rejected as malformed), the others send their refresh token.
///
/// A 503 `common.errUnavailable` is retried twice with a short backoff before it surfaces: past the UniAuth
/// grace period the first refresh after opening the app is one-shot on the server, so a single transient
/// failure there used to land on the splash as "service unavailable" with only a manual retry. This one
/// place covers both the bootstrap and the mid-session interceptor (which shares one in-flight refresh),
/// so a loaded page is not interrupted either. Retrying is safe: a 503 rotated nothing, and a rotation
/// whose answer was lost is answered again inside the server's replay grace. A definite UniAuth refusal
/// (`reason: uniauth_refused`) is not transient and is not retried.
Future<SessionTokens?> postRefresh(Dio raw, {String? refreshToken}) async {
  for (var attempt = 0; ; attempt++) {
    try {
      final res = await raw.post<Map<String, dynamic>>(
        '/auth/refresh',
        data: refreshToken == null ? const <String, Object?>{} : {'refresh_token': refreshToken},
      );
      return SessionTokens.fromJson(res.data ?? const {});
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      // 401 / 403 / 400: the session is really gone. Anything else (5xx, network) is not a logout.
      if (status == 401 || status == 403 || status == 400) return null;
      if (status == 503 && attempt < refreshRetryDelays.length && !_refused(e)) {
        await Future<void>.delayed(withJitter(refreshRetryDelays[attempt]));
        continue;
      }
      rethrow;
    }
  }
}

/// The error body's `reason` says UniAuth definitively refused (misconfigured client): retrying cannot help.
bool _refused(DioException e) {
  final data = e.response?.data;
  return data is Map && data['error'] is Map && (data['error'] as Map)['reason'] == 'uniauth_refused';
}
