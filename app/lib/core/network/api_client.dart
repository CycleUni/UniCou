import 'package:dio/dio.dart';

import '../errors/app_error.dart';
import 'interceptors/auth.dart';
import 'interceptors/error.dart';
import 'interceptors/idempotency.dart';
import 'interceptors/refresh.dart';
import 'interceptors/request_id.dart';
import 'token_store.dart';

export '../errors/app_error.dart';

/// The single HTTP client (SDD §16.6): RequestId → Idempotency → Auth → Refresh → Error.
/// On Web, `withCredentials` makes the browser send the API host's cookies cross-origin (W phase).
class ApiClient {
  ApiClient({required String baseUrl, required this.store, HttpClientAdapter? adapter, void Function()? onSessionEnded})
    : dio = Dio(_options(baseUrl)),
      _raw = Dio(_options(baseUrl)) {
    if (adapter != null) {
      dio.httpClientAdapter = adapter;
      _raw.httpClientAdapter = adapter;
    }
    _raw.interceptors.add(RequestIdInterceptor());
    dio.interceptors.addAll([
      RequestIdInterceptor(),
      IdempotencyInterceptor(),
      AuthInterceptor(store),
      RefreshInterceptor(store: store, raw: _raw, retry: dio.fetch, onSessionEnded: onSessionEnded),
      ErrorInterceptor(),
    ]);
  }

  final Dio dio;
  final Dio _raw;
  final TokenStore store;

  static BaseOptions _options(String baseUrl) => BaseOptions(
    baseUrl: baseUrl,
    connectTimeout: const Duration(seconds: 10),
    receiveTimeout: const Duration(seconds: 20),
    contentType: Headers.jsonContentType,
    responseType: ResponseType.json,
    extra: const {'withCredentials': true},
  );

  /// Unwraps the AppError the ErrorInterceptor attached.
  static AppError errorOf(Object e) =>
      e is DioException && e.error is AppError ? e.error! as AppError : (e is AppError ? e : const AppError(code: 'client.errUnknown'));
}
