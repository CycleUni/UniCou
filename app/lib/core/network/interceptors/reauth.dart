import 'dart:async';

import 'package:dio/dio.dart';

/// 401 `auth.errRecentSignInRequired` (a sensitive action and a sign-in older than 15 minutes) → ask the user to
/// prove who they are again ([prompt], one at a time for every concurrent caller) → replay the request once with
/// the new session. When the prompt is dismissed the original error goes on to the caller.
class ReauthInterceptor extends Interceptor {
  ReauthInterceptor({required this.prompt, required this.retry});

  /// True once `POST /auth/reauth` succeeded and the store holds the new session.
  final Future<bool> Function() prompt;

  /// Replays the original request (the full client, so auth headers are re-applied).
  final Future<Response<dynamic>> Function(RequestOptions) retry;

  Future<bool>? _inflight;

  static const _retried = 'reauthRetried';

  Future<bool> _promptOnce() => _inflight ??= () async {
    try {
      return await prompt();
    } on Object {
      return false;
    } finally {
      scheduleMicrotask(() => _inflight = null);
    }
  }();

  @override
  Future<void> onError(DioException err, ErrorInterceptorHandler handler) async {
    final data = err.response?.data;
    final code = data is Map && data['error'] is Map ? (data['error'] as Map)['code'] : null;
    if (code != 'auth.errRecentSignInRequired' || err.requestOptions.extra[_retried] == true) return handler.next(err);
    if (!await _promptOnce()) return handler.next(err);
    err.requestOptions.extra[_retried] = true;
    try {
      handler.resolve(await retry(err.requestOptions));
    } on DioException catch (e) {
      handler.next(e);
    }
  }
}
