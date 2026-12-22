/// Every failure the UI handles (SDD §16.6, §16.8): a backend error code, the request id for support,
/// optional per-field i18n keys and the server's retry hint.
class AppError implements Exception {
  const AppError({
    required this.code,
    this.status,
    this.fields = const {},
    this.retryAfter,
    this.courseCount,
    this.extra = const {},
    this.requestId,
  });

  /// Network failure before any response (offline, DNS, TLS, timeout).
  const AppError.network() : this(code: 'client.errNetwork');

  /// Backend code like `attendance.errClosed`, or `client.err*` for client-side failures.
  final String code;
  final int? status;

  /// `common.errValidation` field → i18n key.
  final Map<String, String> fields;

  /// From `Retry-After` / `wait` on 429.
  final Duration? retryAfter;

  /// School period table refused (SDD §22.10): how many inheriting courses have meetings outside the new table.
  final int? courseCount;

  /// Any other members of the error object (e.g. `merge_token`, `other` of `auth.errIdentityTaken`, SDD §22.15).
  final Map<String, dynamic> extra;

  /// D53: the server's request id for support, when it sends one (`request_id` in the error body
  /// or an `x-request-id` response header). Shown beside the message by ErrorBanner / ErrorView /
  /// error toasts (the D23 mechanism); null until the backend sends it (backend dependency: waiting
  /// for the backend to provide request_id; the format is unchanged, only a new field is added).
  final String? requestId;

  bool get isUnauthorized => status == 401;
  bool get isThrottled => status == 429;
  bool get isUnavailable => code == 'common.errUnavailable' || code == 'client.errNetwork';

  @override
  String toString() => 'AppError($code)';
}
