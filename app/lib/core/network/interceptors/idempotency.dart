import 'package:dio/dio.dart';

/// Callers that need idempotency pass `Options(extra: {idempotencyKey: key})`, generated once and reused
/// across retries (SDD §16.8), so a resend never creates a second answer or check-in.
const idempotencyKey = 'idempotencyKey';

class IdempotencyInterceptor extends Interceptor {
  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    final key = options.extra[idempotencyKey];
    if (key is String) options.headers['Idempotency-Key'] = key;
    handler.next(options);
  }
}
