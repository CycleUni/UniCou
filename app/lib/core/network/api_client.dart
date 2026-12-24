import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../../features/question_types/item_types.dart';
import '../config/app_version.dart';
import '../errors/app_error.dart';
import 'interceptors/auth.dart';
import 'interceptors/error.dart';
import 'interceptors/idempotency.dart';
import 'interceptors/reauth.dart';
import 'interceptors/refresh.dart';
import 'interceptors/seb.dart';
import 'token_store.dart';

export '../errors/app_error.dart';
export 'retry_policy.dart' show appRetry, noRetry;

/// The single HTTP client (SDD §16.6): Idempotency → Refresh (ahead of an expired token) → Auth → Refresh (on 401) →
/// Reauth → Error → terms-required hook.
/// On Web, `withCredentials` makes the browser send the API host's cookies cross-origin (W phase).
class ApiClient {
  ApiClient({
    required String baseUrl,
    required this.store,
    HttpClientAdapter? adapter,
    void Function()? onSessionEnded,
    Future<bool> Function()? onReauthRequired,
    void Function()? onTermsRequired,
    String? appHeader,
    void Function(String? minVersion)? onAppUpdateRequired,
    DateTime Function()? clock,
  }) : dio = Dio(_options(baseUrl)),
       _raw = Dio(_options(baseUrl)) {
    if (adapter != null) {
      dio.httpClientAdapter = adapter;
      _raw.httpClientAdapter = adapter;
    }
    dio.httpClientAdapter = _CountingAdapter(dio.httpClientAdapter, _countWrite);
    // SDD §22.32.5: platform and version on every request (Web too; CORS allows the header).
    final header = appHeader == null
        ? null
        : InterceptorsWrapper(
            onRequest: (o, handler) {
              o.headers[appHeaderName] = appHeader;
              o.headers[itemTypesHeaderName] = newItemTypes;
              handler.next(o);
            },
          );
    _raw.interceptors.addAll([?header, ErrorInterceptor()]);
    dio.interceptors.addAll([
      ?header,
      IdempotencyInterceptor(),
      SebInterceptor(retry: dio.fetch),
      // Before Auth: a refresh ahead of an expired token must happen before the header is set.
      RefreshInterceptor(store: store, raw: _raw, retry: dio.fetch, onSessionEnded: onSessionEnded, clock: clock),
      AuthInterceptor(store),
      ReauthInterceptor(prompt: onReauthRequired ?? () async => false, retry: dio.fetch),
      ErrorInterceptor(),
      // The terms changed mid-session: every call answers this until they are accepted again.
      InterceptorsWrapper(
        onError: (e, handler) {
          final err = errorOf(e);
          if (err.code == 'auth.errTermsRequired') onTermsRequired?.call();
          // An exam needs a newer App (426): the app-wide notice; the exam page shows it in place of its error.
          if (err.code == appUpdateRequiredCode) onAppUpdateRequired?.call(err.extra['min_version'] as String?);
          handler.next(e);
        },
      ),
    ]);
  }

  /// Moves with every write, as it starts and again as it ends (one under way during a read may or may not be in its answer). A list
  /// compares it around a page opened above it: when nothing was written there, it has nothing of its own to read again (see
  /// `AwayFromList`).
  int get writes => _writes;
  int _writes = 0;

  void _countWrite(RequestOptions o) {
    if (o.method != 'GET' && !_notesOnly.hasMatch(o.path)) _writes++;
  }

  /// Requests that change no list: a socket ticket, and what this person has seen or read (each list keeps that itself).
  static final _notesOnly = RegExp(r'/(live/ticket|seen|read)$');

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

  /// One explicit refresh outside the 401 path — used by the session bootstrap, where the access token
  /// (native memory, or an expired web cookie) is simply absent and the API answers `common.errUnauthorized`.
  /// Null when the session is gone, else the response (with the account in `user`); network / 5xx errors
  /// propagate (they are not a logout).
  Future<SessionTokens?> refreshSession() => store.refresh(_raw);

  /// Unwraps the AppError the ErrorInterceptor attached.
  static AppError errorOf(Object e) =>
      e is DioException && e.error is AppError ? e.error! as AppError : (e is AppError ? e : const AppError(code: 'client.errUnknown'));
}

/// 426: the exam needs a newer App (`min_version`, SDD §22.32.5).
const appUpdateRequiredCode = 'exam.errAppUpdateRequired';

/// Runs a request and rethrows its failure as the AppError the ErrorInterceptor attached, so feature
/// code only ever sees AppError.
Future<T> apiCall<T>(Future<T> Function() request) async {
  try {
    return await request();
  } on DioException catch (e) {
    throw ApiClient.errorOf(e);
  }
}

/// Tells [onRequest] about each request as it goes out and as its answer (or failure) comes in, without delaying either.
class _CountingAdapter implements HttpClientAdapter {
  _CountingAdapter(this._inner, this.onRequest);
  final HttpClientAdapter _inner;
  final void Function(RequestOptions) onRequest;

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) {
    onRequest(options);
    final answer = _inner.fetch(options, requestStream, cancelFuture);
    answer.then<void>((_) => onRequest(options), onError: (_) => onRequest(options)).ignore();
    return answer;
  }

  @override
  void close({bool force = false}) => _inner.close(force: force);
}
