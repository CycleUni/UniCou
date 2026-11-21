import 'package:dio/dio.dart';

import '../token_store.dart';

/// Bearer for native / web_bearer; nothing for cookie web (the browser sends cookies with credentials).
class AuthInterceptor extends Interceptor {
  AuthInterceptor(this.store);
  final TokenStore store;

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    final token = store.accessToken;
    if (token != null) options.headers['Authorization'] = 'Bearer $token';
    handler.next(options);
  }
}
