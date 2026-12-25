import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/core/network/api_client.dart';
import 'package:unicou_app/core/network/interceptors/idempotency.dart';
import 'package:unicou_app/core/network/interceptors/seb.dart';
import 'package:unicou_app/core/network/token_store.dart';
import 'package:unicou_app/core/network/token_stores.dart';

import '../../helpers/fake_adapter.dart';

void main() {
  test('SEB keys go with activity requests and picture download URLs, nothing else', () {
    expect(sebChecked('/activities/a1'), isTrue);
    expect(sebChecked('/activities/a1/submission'), isTrue);
    expect(sebChecked('/uploads/f1/download-url'), isTrue);
    expect(sebChecked('/uploads'), isFalse);
    expect(sebChecked('/me'), isFalse);
  });

  group('short-lived nonce (strict_nonce, docs/05-seb-api.md §2.7)', () {
    setUp(SebNonces.reset);
    const h = 'x-unicou-seb-nonce';

    test('the token from each answer goes into the next request of that exam and its pictures, with no extra request', () async {
      var issued = 0;
      final a = FakeAdapter((o) async => FakeResponse(200, {'ok': true}, {h: 'n1.${++issued}'}));
      final c = ApiClient(baseUrl: 'https://x/api/v1', store: MemoryTokenStore(), adapter: a);
      await c.dio.get<dynamic>('/activities/a1/seb/status');
      await c.dio.get<dynamic>('/activities/a1');
      await c.dio.post<dynamic>('/uploads/f1/download-url');
      await c.dio.post<dynamic>('/activities/a1/submission');
      await c.dio.put<dynamic>('/activities/a1/draft');
      expect(a.requests.map((r) => r.path), [
        '/activities/a1/seb/status',
        '/activities/a1',
        '/uploads/f1/download-url',
        '/activities/a1/submission',
        '/activities/a1/draft',
      ]);
      expect(a.requests.map((r) => r.queryParameters['seb_nonce']), [null, 'n1.1', 'n1.2', 'n1.3', 'n1.4']);
      expect(SebNonces.isStrict('a1'), isTrue);
    });

    test('a 403 seb.nonce carrying a fresh token is replayed once with it', () async {
      final sent = <Object?>[];
      final a = FakeAdapter((o) async {
        sent.add(o.queryParameters['seb_nonce']);
        if (o.queryParameters['seb_nonce'] != 'n1.fresh') {
          return FakeResponse.error(403, 'common.errForbidden', extra: {'reason': 'seb.nonce'}, headers: {h: 'n1.fresh'});
        }
        return const FakeResponse(200, {'ok': true});
      });
      final c = ApiClient(baseUrl: 'https://x/api/v1', store: MemoryTokenStore(), adapter: a);
      await c.dio.get<dynamic>('/activities/a1');
      expect(sent, [null, 'n1.fresh']);
    });

    test('an exam without it gets no token, and a second seb.nonce refusal is not replayed again', () async {
      final a = FakeAdapter((o) async {
        if (o.path == '/activities/a2') {
          return FakeResponse.error(403, 'common.errForbidden', extra: {'reason': 'seb.nonce'}, headers: {h: 'n1.x'});
        }
        return const FakeResponse(200, {});
      });
      final c = ApiClient(baseUrl: 'https://x/api/v1', store: MemoryTokenStore(), adapter: a);
      await c.dio.get<dynamic>('/activities/a1');
      expect(a.requests.single.queryParameters.containsKey('seb_nonce'), isFalse);
      await expectLater(c.dio.get<dynamic>('/activities/a2'), throwsA(isA<DioException>()));
      expect(a.requests.where((r) => r.path == '/activities/a2'), hasLength(2));
      expect(a.requests.where((r) => r.path.endsWith('/seb/nonce')), isEmpty);
    });
  });

  test('requests use the /api/v1 base, credentials, and carry no request id', () async {
    final a = FakeAdapter((_) async => const FakeResponse(200, {'ok': true}));
    final c = ApiClient(baseUrl: 'https://api.example/api/v1', store: MemoryTokenStore(), adapter: a);
    await c.dio.get<dynamic>('/me');
    final o = a.requests.single;
    expect(o.uri.toString(), 'https://api.example/api/v1/me');
    expect(o.headers.containsKey('X-Request-Id'), isFalse);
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
          .having((e) => e.fields['email'], 'field', 'common.validation.invalidEmail'),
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
