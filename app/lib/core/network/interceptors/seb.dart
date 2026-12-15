import 'package:dio/dio.dart';

import '../seb_headers_stub.dart' if (dart.library.js_interop) '../seb_headers_web.dart';

/// Requests the API may refuse outside Safe Exam Browser: an activity's, and the URL of a question picture.
bool sebChecked(String path) => path.startsWith('/activities/') || (path.startsWith('/uploads/') && path.endsWith('/download-url'));

/// The query parameter a one-time nonce travels in (the API's `NONCE_PARAM`).
const sebNonceParam = 'seb_nonce';

final _protected = RegExp(r'^/activities/([^/]+)(/responses|/submission|/my-response)?$');
final _picture = RegExp(r'^/uploads/[^/]+/download-url$');

/// Exams that want a fresh one-time nonce on every protected request (`strict_nonce`, docs/05-seb-api.md §2.7),
/// learned from `GET …/seb/status` or from a 403 `seb.nonce`, and the exam the page reads now (a picture's request
/// carries that exam's nonce).
abstract final class SebNonces {
  static final _strict = <String>{};
  static String? _current;

  static void markStrict(String activityId) => _strict.add(activityId);
  static bool isStrict(String activityId) => _strict.contains(activityId);

  /// Tests.
  static void reset() {
    _strict.clear();
    _current = null;
  }
}

/// Inside Safe Exam Browser, adds the keys the API checks to those requests (see `sebHeaders`). For an exam with
/// `strict_nonce` it first fetches a nonce and puts it where SEB's hash covers it: in the request's query (SEB's own
/// headers hash the request URL) and in the page URL the JavaScript API's keys are computed for (`sebHeaders`).
class SebInterceptor extends Interceptor {
  SebInterceptor({this.fetchNonce, this.retry});

  /// `POST /activities/{aid}/seb/nonce`; null when it failed (the API then refuses and says why).
  final Future<String?> Function(String activityId)? fetchNonce;

  /// Replays a request refused for want of a nonce, once.
  final Future<Response<dynamic>> Function(RequestOptions)? retry;

  static const _retried = 'sebNonceRetried';

  String? _activityOf(String path) => _protected.firstMatch(path)?.group(1) ?? (_picture.hasMatch(path) ? SebNonces._current : null);

  @override
  Future<void> onRequest(RequestOptions options, RequestInterceptorHandler handler) async {
    if (!sebChecked(options.path)) return handler.next(options);
    final own = _protected.firstMatch(options.path)?.group(1);
    if (own != null) SebNonces._current = own;
    final aid = _activityOf(options.path);
    final fetch = fetchNonce;
    String? nonce;
    if (aid != null && fetch != null && SebNonces.isStrict(aid)) {
      try {
        nonce = await fetch(aid);
      } on Object {
        nonce = null;
      }
      if (nonce != null) options.queryParameters = {...options.queryParameters, sebNonceParam: nonce};
    }
    options.headers.addAll(await sebHeaders(nonce: nonce));
    handler.next(options);
  }

  @override
  Future<void> onError(DioException err, ErrorInterceptorHandler handler) async {
    final data = err.response?.data;
    final error = data is Map && data['error'] is Map ? data['error'] as Map : const <String, Object?>{};
    final aid = _activityOf(err.requestOptions.path);
    final again = retry;
    if (err.response?.statusCode != 403 ||
        error['reason'] != 'seb.nonce' ||
        aid == null ||
        again == null ||
        err.requestOptions.extra[_retried] == true) {
      return handler.next(err);
    }
    SebNonces.markStrict(aid);
    err.requestOptions.extra[_retried] = true;
    try {
      handler.resolve(await again(err.requestOptions));
    } on DioException catch (e) {
      handler.next(e);
    }
  }
}
