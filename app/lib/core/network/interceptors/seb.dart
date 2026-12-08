import 'package:dio/dio.dart';

import '../seb_headers_stub.dart' if (dart.library.js_interop) '../seb_headers_web.dart';

/// Inside Safe Exam Browser, adds the keys the API checks to every request for an activity (see `sebHeaders`).
class SebInterceptor extends Interceptor {
  @override
  Future<void> onRequest(RequestOptions options, RequestInterceptorHandler handler) async {
    if (options.path.startsWith('/activities/')) options.headers.addAll(await sebHeaders());
    handler.next(options);
  }
}
