import 'package:dio/dio.dart';

/// How a client authenticates (SDD §6.2, §16.6). Sent as `client` on login and activation.
enum ClientKind {
  web('web'),
  webBearer('web_bearer'),
  native('native');

  const ClientKind(this.wire);
  final String wire;
}

/// What a login / activation / refresh response hands back.
class SessionTokens {
  const SessionTokens({this.accessToken, this.refreshToken, this.accessExpiresAt});

  factory SessionTokens.fromJson(Map<String, dynamic> j) => SessionTokens(
    accessToken: j['access_token'] as String?,
    refreshToken: j['refresh_token'] as String?,
    accessExpiresAt: j['access_expires_at'] is int ? DateTime.fromMillisecondsSinceEpoch(j['access_expires_at'] as int) : null,
  );

  final String? accessToken;
  final String? refreshToken;
  final DateTime? accessExpiresAt;
}

/// Where credentials live. Three implementations (SDD §16.6):
///  - cookie web: nothing in Dart — HttpOnly cookies on the API host;
///  - bearer web fallback: access + refresh in memory only (reload = sign in again);
///  - native: access in memory, refresh in the platform keystore.
abstract class TokenStore {
  ClientKind get clientKind;

  /// Bearer access token, or null when the browser's cookies authenticate.
  String? get accessToken;

  DateTime? get accessExpiresAt;

  Future<void> save(SessionTokens tokens);

  /// One refresh round trip on [raw] (a Dio without the refresh interceptor). Returns false when the
  /// session is gone (revoked / expired), true when new tokens were stored.
  Future<bool> refresh(Dio raw);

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
