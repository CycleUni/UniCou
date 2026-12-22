import 'dart:convert';

import 'package:dio/dio.dart';

import '../../errors/app_error.dart';

/// DioException → AppError (SDD §16.6). The backend body is `{error: {code, fields?, wait?}}`.
AppError toAppError(DioException e) {
  final res = e.response;
  if (res == null) return const AppError.network();
  final body = _decodeBytes(res.data);
  final err = body is Map && body['error'] is Map ? Map<String, dynamic>.from(body['error'] as Map) : const <String, dynamic>{};
  final retryHeader = int.tryParse(res.headers.value('retry-after') ?? '');
  final wait = err['wait'] is int ? err['wait'] as int : retryHeader;
  // D53: the request id for support, wherever the backend puts it (error body, envelope, or
  // header). Absent today: the field stays null and nothing extra is shown (backend dependency:
  // waiting for the backend to provide request_id; frontend parsing and display are ready, and
  // the data format is unchanged).
  final requestId = err['request_id'] ?? (body is Map ? body['request_id'] : null) ?? res.headers.value('x-request-id');
  return AppError(
    code: err['code'] is String ? err['code'] as String : 'client.errHttp${res.statusCode ?? 0}',
    status: res.statusCode,
    fields: err['fields'] is Map ? Map<String, String>.from((err['fields'] as Map).map((k, v) => MapEntry('$k', '$v'))) : const {},
    retryAfter: wait == null ? null : Duration(seconds: wait),
    courseCount: err['course_count'] is int ? err['course_count'] as int : null,
    extra: err,
    requestId: requestId is String && requestId.isNotEmpty ? requestId : null,
  );
}

/// Downloads (`ResponseType.bytes`) receive their error body as bytes: decode the JSON envelope.
Object? _decodeBytes(Object? data) {
  if (data is! List<int>) return data;
  try {
    return jsonDecode(utf8.decode(data));
  } on FormatException {
    return null;
  }
}

class ErrorInterceptor extends Interceptor {
  @override
  void onError(DioException err, ErrorInterceptorHandler handler) {
    handler.next(err.copyWith(error: toAppError(err)));
  }
}
