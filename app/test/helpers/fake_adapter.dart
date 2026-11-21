import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:unicou_app/core/network/api_client.dart';

typedef Handler = Future<FakeResponse> Function(RequestOptions options);

class FakeResponse {
  const FakeResponse(this.status, [this.body, this.headers = const {}, this.bytes]);
  final int status;
  final Object? body;
  final Map<String, String> headers;

  /// Raw body (e.g. a CSV download) instead of JSON.
  final List<int>? bytes;

  static FakeResponse error(int status, String code, {Map<String, dynamic> extra = const {}, Map<String, String> headers = const {}}) =>
      FakeResponse(status, {
        'error': {'code': code, 'request_id': 'req-$status', ...extra},
      }, headers);
}

/// Records requests and answers them with [handler]; throws a connection error when it returns null.
class FakeAdapter implements HttpClientAdapter {
  FakeAdapter(this.handler);
  final Handler handler;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    requests.add(options);
    final r = await handler(options);
    final raw = r.bytes;
    if (raw != null) {
      return ResponseBody.fromBytes(
        raw,
        r.status,
        headers: {
          for (final e in r.headers.entries) e.key: [e.value],
        },
      );
    }
    return ResponseBody.fromString(
      r.body == null ? '' : jsonEncode(r.body),
      r.status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
        for (final e in r.headers.entries) e.key: [e.value],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

/// The AppError a request failed with, or null if it succeeded.
Future<AppError?> failureOf(Future<Object?> request) async {
  try {
    await request;
    return null;
  } catch (e) {
    return ApiClient.errorOf(e);
  }
}
