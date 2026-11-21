/// Every failure the UI handles (SDD §16.6, §16.8): a backend error code, the request id for support,
/// optional per-field i18n keys and the server's retry hint.
class AppError implements Exception {
  const AppError({required this.code, this.requestId, this.status, this.fields = const {}, this.retryAfter});

  /// Network failure before any response (offline, DNS, TLS, timeout).
  const AppError.network() : this(code: 'client.errNetwork');

  /// Backend code like `attendance.errClosed`, or `client.err*` for client-side failures.
  final String code;
  final String? requestId;
  final int? status;

  /// `common.errValidation` field → i18n key.
  final Map<String, String> fields;

  /// From `Retry-After` / `wait` on 429.
  final Duration? retryAfter;

  bool get isUnauthorized => status == 401;
  bool get isThrottled => status == 429;
  bool get isUnavailable => code == 'common.errUnavailable' || code == 'client.errNetwork';

  @override
  String toString() => 'AppError($code${requestId == null ? '' : ', request_id: $requestId'})';
}
