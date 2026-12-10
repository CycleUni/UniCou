import 'package:dio/dio.dart';

import '../seb_headers_stub.dart' if (dart.library.js_interop) '../seb_headers_web.dart';

/// Requests the API may refuse outside Safe Exam Browser: an activity's, and the URL of a question picture.
bool sebChecked(String path) => path.startsWith('/activities/') || (path.startsWith('/uploads/') && path.endsWith('/download-url'));

/// Inside Safe Exam Browser, adds the keys the API checks to those requests (see `sebHeaders`).
class SebInterceptor extends Interceptor {
  @override
  Future<void> onRequest(RequestOptions options, RequestInterceptorHandler handler) async {
    if (sebChecked(options.path)) options.headers.addAll(await sebHeaders());
    handler.next(options);
  }
}
