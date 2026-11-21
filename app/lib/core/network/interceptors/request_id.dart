import 'package:dio/dio.dart';
import 'package:uuid/uuid.dart';

/// UUIDv7 X-Request-Id on every call (SDD §7 #32) so the backend logs and the error screen agree.
class RequestIdInterceptor extends Interceptor {
  RequestIdInterceptor([Uuid? uuid]) : _uuid = uuid ?? const Uuid();
  final Uuid _uuid;

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    options.headers['X-Request-Id'] ??= _uuid.v7();
    handler.next(options);
  }
}
