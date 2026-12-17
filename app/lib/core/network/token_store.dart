import 'package:dio/dio.dart';

/// How a client authenticates (SDD §6.2, §16.6). Sent as `client` on sign-in.
enum ClientKind {
  web('web'),
  webBearer('web_bearer'),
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
///  - bearer web fallback: access + refresh in memory only (reload = sign in again);
///  - native: access and refresh in the platform keystore (a cold start within the access token's hour needs no refresh).
abstract class TokenStore {
  ClientKind get clientKind;

  /// Bearer access token, or null when the browser's cookies authenticate.
  String? get accessToken;

  DateTime? get accessExpiresAt;

  Future<void> save(SessionTokens tokens);

  /// One refresh round trip on [raw] (a Dio without the refresh interceptor). Returns null when the
  /// session is gone (revoked / expired), else what the server answered (already stored).
  Future<SessionTokens?> refresh(Dio raw);

  /// Cheap pre-check for app start: could a session exist at all?
  Future<bool> mayHaveSession();

  Future<void> clear();
}

/// Shared refresh call: the cookie channel sends `{}` (an empty body with a JSON content type was once
/// rejected as malformed), the others send their refresh token.
Future<SessionTokens?> postRefresh(Dio raw, {String? refreshToken}) async {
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
    rethrow;
  }
}
