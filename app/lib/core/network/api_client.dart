import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../config/app_version.dart';
import '../errors/app_error.dart';
import 'interceptors/auth.dart';
import 'interceptors/error.dart';
import 'interceptors/idempotency.dart';
import 'interceptors/reauth.dart';
import 'interceptors/refresh.dart';
import 'interceptors/seb.dart';
import 'interceptors/session_gate.dart';
import 'token_store.dart';

export '../errors/app_error.dart';
export 'interceptors/session_gate.dart' show ownRequest;
export 'retry_policy.dart' show appRetry, noRetry;

/// The single HTTP client (SDD §16.6): session gate → Idempotency → Refresh (ahead of an expired token) → Auth → Refresh (on 401) →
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
    DateTime Function()? clock,
    SessionGate? gate,
  }) : dio = gate == null ? Dio(_options(baseUrl)) : _GatedDio(_options(baseUrl), gate),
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
              handler.next(o);
            },
          );
    _raw.interceptors.addAll([
      ?header,
      ErrorInterceptor(),
      // Every attempt of the refresh under way, so that it can be cancelled as a whole.
      InterceptorsWrapper(
        onRequest: (o, handler) {
          o.cancelToken = _refreshCancel;
          handler.next(o);
        },
      ),
    ]);
    dio.interceptors.addAll([
      if (gate != null) SessionGateInterceptor(gate),
      ?header,
      IdempotencyInterceptor(),
      SebInterceptor(retry: dio.fetch),
      // Before Auth: a refresh ahead of an expired token must happen before the header is set.
      RefreshInterceptor(store: store, refresh: refreshSession, retry: dio.fetch, onSessionEnded: onSessionEnded, clock: clock),
      AuthInterceptor(store),
      ReauthInterceptor(prompt: onReauthRequired ?? () async => false, retry: dio.fetch),
      ErrorInterceptor(),
      // The terms changed mid-session: every call answers this until they are accepted again.
      InterceptorsWrapper(
        onError: (e, handler) {
          final err = errorOf(e);
          if (err.code == 'auth.errTermsRequired') onTermsRequired?.call();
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
  ///
  /// One at a time, shared with the interceptor's: the refresh token is single-use, and two at once could end the session.
  Future<SessionTokens?> refreshSession() {
    if (_refreshing case final running?) return running;
    final cancel = _refreshCancel = CancelToken();
    return _refreshing = store.refresh(_raw).whenComplete(() {
      if (identical(_refreshCancel, cancel)) _refreshing = null;
    });
  }

  Future<SessionTokens?>? _refreshing;
  CancelToken _refreshCancel = CancelToken();

  /// Gives up the refresh under way, if any: it fails like the network, and the next one does not join it.
  void cancelRefresh() {
    if (_refreshing == null) return;
    _refreshing = null;
    _refreshCancel.cancel();
  }

  /// Unwraps the AppError the ErrorInterceptor attached.
  static AppError errorOf(Object e) =>
      e is DioException && e.error is AppError ? e.error! as AppError : (e is AppError ? e : const AppError(code: 'client.errUnknown'));
}

/// Runs a request and rethrows its failure as the AppError the ErrorInterceptor attached, so feature
/// code only ever sees AppError.
Future<T> apiCall<T>(Future<T> Function() request) async {
  try {
    return await request();
  } on DioException catch (e) {
    throw ApiClient.errorOf(e);
  }
}

/// The platform's Dio, noting on every request whose it is before anything else runs ([stampAccount]).
class _GatedDio with DioMixin implements Dio {
  _GatedDio(BaseOptions base, this._gate) {
    options = base;
    httpClientAdapter = HttpClientAdapter();
  }

  final SessionGate _gate;

  @override
  Future<Response<T>> fetch<T>(RequestOptions requestOptions) {
    stampAccount(requestOptions, _gate);
    return super.fetch<T>(requestOptions);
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
