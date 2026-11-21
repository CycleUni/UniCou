import 'dart:async';

import 'package:dio/dio.dart';

import '../token_store.dart';

/// 401 `auth.errTokenExpired` → one refresh shared by every concurrent caller → replay the request once
/// (SDD §16.6). A failed refresh clears the store and reports [onSessionEnded].
class RefreshInterceptor extends Interceptor {
  RefreshInterceptor({required this.store, required this.raw, required this.retry, this.onSessionEnded});

  final TokenStore store;

  /// Dio without this interceptor, used for the refresh call itself.
  final Dio raw;

  /// Replays the original request (the full client, so auth headers are re-applied).
  final Future<Response<dynamic>> Function(RequestOptions) retry;
  final void Function()? onSessionEnded;

  Future<bool>? _inflight;

  static const _retried = 'refreshRetried';

  Future<bool> _refreshOnce() {
    return _inflight ??= () async {
      try {
        final ok = await store.refresh(raw);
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
  Future<void> onError(DioException err, ErrorInterceptorHandler handler) async {
    final res = err.response;
    final data = res?.data;
    final code = data is Map && data['error'] is Map ? (data['error'] as Map)['code'] : null;
    final expired = res?.statusCode == 401 && code == 'auth.errTokenExpired';
    if (!expired || err.requestOptions.extra[_retried] == true || err.requestOptions.path == '/auth/refresh') {
      return handler.next(err);
    }
    try {
      if (!await _refreshOnce()) return handler.next(err);
      err.requestOptions.extra[_retried] = true;
      handler.resolve(await retry(err.requestOptions));
    } on DioException catch (e) {
      handler.next(e);
    }
  }
}
