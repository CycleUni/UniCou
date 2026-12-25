import 'package:dio/dio.dart';

import '../seb_headers_stub.dart' if (dart.library.js_interop) '../seb_headers_web.dart';

/// Requests the API may refuse outside Safe Exam Browser: an activity's, and the URL of a question picture.
bool sebChecked(String path) => path.startsWith('/activities/') || (path.startsWith('/uploads/') && path.endsWith('/download-url'));

/// The query parameter a nonce travels in (the API's `NONCE_PARAM`).
const sebNonceParam = 'seb_nonce';

/// The answer header that carries an exam's current nonce (the API's `H_NONCE`).
const sebNonceHeader = 'x-unicou-seb-nonce';

final _activity = RegExp(r'^/activities/([^/]+)');
final _protected = RegExp(r'^/activities/([^/]+)(/responses|/submission|/my-response|/draft)?$');
final _picture = RegExp(r'^/uploads/[^/]+/download-url$');

/// The latest nonce of each exam with `strict_nonce` (docs/05-seb-api.md §2.7). The API hands the current one out in
/// [sebNonceHeader] on `GET …/seb/status` and on every protected answer, refusals included, so the App never asks
/// for one; and the exam the page reads now (a picture's request carries that exam's nonce).
abstract final class SebNonces {
  static final _latest = <String, String>{};
  static String? _current;

  static bool isStrict(String activityId) => _latest.containsKey(activityId);

  /// Tests.
  static void reset() {
    _latest.clear();
    _current = null;
  }
}

/// Inside Safe Exam Browser, adds the keys the API checks to those requests (see `sebHeaders`). For an exam with
/// `strict_nonce` it puts the latest nonce where SEB's hash covers it: in the request's query (SEB's own headers hash
/// the request URL) and in the page URL the JavaScript API's keys are computed for (`sebHeaders`).
class SebInterceptor extends Interceptor {
  SebInterceptor({this.retry});

  /// Replays a request refused for a stale nonce, once, with the fresh one the refusal carried.
  final Future<Response<dynamic>> Function(RequestOptions)? retry;

  static const _retried = 'sebNonceRetried';

  String? _activityOf(String path) => _activity.firstMatch(path)?.group(1) ?? (_picture.hasMatch(path) ? SebNonces._current : null);

  void _learn(RequestOptions options, Headers? headers) {
    final nonce = headers?.value(sebNonceHeader);
    final aid = _activityOf(options.path);
    if (nonce != null && nonce.isNotEmpty && aid != null) SebNonces._latest[aid] = nonce;
  }

  @override
  Future<void> onRequest(RequestOptions options, RequestInterceptorHandler handler) async {
    if (!sebChecked(options.path)) return handler.next(options);
    final own = _protected.firstMatch(options.path)?.group(1);
    if (own != null) SebNonces._current = own;
    final aid = _protected.hasMatch(options.path) || _picture.hasMatch(options.path) ? _activityOf(options.path) : null;
    final nonce = aid == null ? null : SebNonces._latest[aid];
    if (nonce != null) options.queryParameters = {...options.queryParameters, sebNonceParam: nonce};
    options.headers.addAll(await sebHeaders(nonce: nonce));
    handler.next(options);
  }

  @override
  void onResponse(Response<dynamic> response, ResponseInterceptorHandler handler) {
    if (sebChecked(response.requestOptions.path)) _learn(response.requestOptions, response.headers);
    handler.next(response);
  }

  @override
  Future<void> onError(DioException err, ErrorInterceptorHandler handler) async {
    final options = err.requestOptions;
    if (sebChecked(options.path)) _learn(options, err.response?.headers);
    final data = err.response?.data;
    final error = data is Map && data['error'] is Map ? data['error'] as Map : const <String, Object?>{};
    final again = retry;
    if (err.response?.statusCode != 403 ||
        error['reason'] != 'seb.nonce' ||
        err.response?.headers.value(sebNonceHeader) == null ||
        again == null ||
        options.extra[_retried] == true) {
      return handler.next(err);
    }
    options.extra[_retried] = true;
    options.queryParameters = Map.of(options.queryParameters)..remove(sebNonceParam);
    try {
      handler.resolve(await again(options));
    } on DioException catch (e) {
      handler.next(e);
    }
  }
}
