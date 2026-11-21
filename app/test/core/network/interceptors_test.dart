import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/core/network/api_client.dart';
import 'package:unicou_app/core/network/interceptors/idempotency.dart';
import 'package:unicou_app/core/network/token_store.dart';
import 'package:unicou_app/core/network/token_stores.dart';

import '../../helpers/fake_adapter.dart';

void main() {
  test('every request gets a UUIDv7 X-Request-Id and the /api/v1 base', () async {
    final a = FakeAdapter((_) async => const FakeResponse(200, {'ok': true}));
    final c = ApiClient(baseUrl: 'https://api.example/api/v1', store: MemoryTokenStore(), adapter: a);
    await c.dio.get<dynamic>('/me');
    final o = a.requests.single;
    expect(o.uri.toString(), 'https://api.example/api/v1/me');
    expect(o.headers['X-Request-Id'], matches(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')));
    expect(o.extra['withCredentials'], isTrue);
  });

  test('Idempotency-Key comes from the caller and is reused verbatim', () async {
    final a = FakeAdapter((_) async => const FakeResponse(200, {}));
    final c = ApiClient(baseUrl: 'https://x/api/v1', store: MemoryTokenStore(), adapter: a);
    await c.dio.post<dynamic>('/attendance/a/check-in', options: Options(extra: {idempotencyKey: 'k-1'}));
    await c.dio.post<dynamic>('/attendance/a/check-in', options: Options(extra: {idempotencyKey: 'k-1'}));
    expect(a.requests.map((r) => r.headers['Idempotency-Key']), ['k-1', 'k-1']);
  });

  test('Bearer for memory / native stores, nothing for cookie web', () async {
    final a = FakeAdapter((_) async => const FakeResponse(200, {}));
    final mem = MemoryTokenStore();
    await mem.save(const SessionTokens(accessToken: 'acc'));
    await ApiClient(baseUrl: 'https://x/api/v1', store: mem, adapter: a).dio.get<dynamic>('/me');
    expect(a.requests.last.headers['Authorization'], 'Bearer acc');
    await ApiClient(
      baseUrl: 'https://x/api/v1',
      store: WebTokenStore(sameOrigin: false, readCookieHints: () => ''),
      adapter: a,
    ).dio.get<dynamic>('/me');
    expect(a.requests.last.headers.containsKey('Authorization'), isFalse);
  });

  test('backend errors become AppError with code, request id, fields and retry-after', () async {
    final a = FakeAdapter((o) async {
      if (o.path == '/v') {
        return FakeResponse.error(
          400,
          'common.errValidation',
          extra: {
            'fields': {'email': 'common.validation.invalidEmail'},
          },
        );
      }
      return FakeResponse.error(429, 'common.errThrottled', extra: {'wait': 12}, headers: {'retry-after': '12'});
    });
    final c = ApiClient(baseUrl: 'https://x/api/v1', store: MemoryTokenStore(), adapter: a);
    final v = await failureOf(c.dio.get<dynamic>('/v'));
    expect(
      v,
      isA<AppError>()
          .having((e) => e.code, 'code', 'common.errValidation')
          .having((e) => e.fields['email'], 'field', 'common.validation.invalidEmail')
          .having((e) => e.requestId, 'rid', 'req-400'),
    );
    final t = await failureOf(c.dio.get<dynamic>('/t'));
    expect(t?.retryAfter, const Duration(seconds: 12));
    expect(t?.isThrottled, isTrue);
  });

  test('connection failures become client.errNetwork', () async {
    final a = FakeAdapter((o) async => throw DioException.connectionError(requestOptions: o, reason: 'offline'));
    final c = ApiClient(baseUrl: 'https://x/api/v1', store: MemoryTokenStore(), adapter: a);
    final e = await failureOf(c.dio.get<dynamic>('/me'));
    expect(e?.code, 'client.errNetwork');
    expect(e?.isUnavailable, isTrue);
  });
}
