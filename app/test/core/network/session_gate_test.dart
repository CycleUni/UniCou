import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/core/network/api_client.dart';
import 'package:unicou_app/core/network/interceptors/session_gate.dart';
import 'package:unicou_app/core/network/token_store.dart';
import 'package:unicou_app/core/network/token_stores.dart';

import '../../helpers/fake_adapter.dart';

void main() {
  late SessionGate gate;
  late FakeAdapter adapter;
  late ApiClient client;

  setUp(() {
    gate = SessionGate();
    adapter = FakeAdapter((_) async => const FakeResponse(200, {'ok': true}));
    client = ApiClient(baseUrl: 'https://x/api/v1', store: MemoryTokenStore(), adapter: adapter, gate: gate);
  });

  Future<AppError?> ask(String path) => failureOf(client.dio.get<dynamic>(path));
  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 20));

  test('open at first: a request goes straight out', () async {
    expect(gate.held, isFalse);
    expect(await ask('/a'), isNull);
    expect(adapter.requests, hasLength(1));
  });

  test('ten requests at once make one check, then all go out', () async {
    var checks = 0;
    final answer = Completer<void>();
    gate.hold(() {
      checks++;
      return answer.future;
    });
    final all = [for (var i = 0; i < 10; i++) ask('/r$i')];
    await settle();
    expect(checks, 1);
    expect(adapter.requests, isEmpty);
    answer.complete();
    expect(await Future.wait(all), everyElement(isNull));
    expect(adapter.requests, hasLength(10));
    expect(gate.held, isFalse);
  });

  test('no connection: they fail with client.errNetwork, and the next request checks again', () async {
    var checks = 0;
    gate.hold(() async {
      final first = ++checks == 1;
      await settle();
      if (first) throw const AppError.network();
    });
    final failed = await Future.wait([ask('/a'), ask('/b')]);
    expect([for (final e in failed) e?.code], ['client.errNetwork', 'client.errNetwork']);
    expect((checks, gate.held), (1, true));
    expect(adapter.requests, isEmpty);
    expect(await ask('/c'), isNull);
    expect(checks, 2);
    expect(adapter.requests.single.path, '/c');
  });

  test('whatever the check failed with, the waiting ones see a network failure', () async {
    gate.hold(() async => throw const AppError(code: 'common.errUnavailable', status: 503));
    expect((await ask('/a'))?.code, 'client.errNetwork');
    expect(gate.held, isTrue);
  });

  test('drop() fails the waiting ones; none reaches the adapter', () async {
    final answer = Completer<void>();
    gate.hold(() => answer.future);
    final all = [for (var i = 0; i < 3; i++) ask('/r$i')];
    await settle();
    gate.drop();
    expect([for (final e in await Future.wait(all)) e?.code], everyElement('client.errNetwork'));
    // The check's answer comes too late to matter.
    answer.complete();
    await settle();
    expect(adapter.requests, isEmpty);
    expect(await ask('/next'), isNull);
  });

  test('a request made just before drop(), not at the gate yet, is not sent either', () async {
    gate.hold(() => Completer<void>().future);
    // Dio reaches the first interceptor only in a later turn of the event loop.
    final late = ask('/first-account');
    gate.drop();
    expect((await late)?.code, 'client.errNetwork');
    expect(adapter.requests, isEmpty);
  });

  test('open() lets the waiting ones out without an answer; a late failure closes nothing', () async {
    final answer = Completer<void>();
    gate.hold(() => answer.future);
    final waiting = ask('/a');
    await settle();
    gate.open();
    expect(await waiting, isNull);
    answer.completeError(const AppError.network());
    await settle();
    expect(gate.held, isFalse);
  });

  test("the check's own request passes a held gate", () async {
    gate.hold(() => Completer<void>().future);
    final res = await client.dio.get<dynamic>('/me', options: ownRequest());
    expect(res.statusCode, 200);
  });

  test('an explicit refresh and one the interceptor needs are the same request', () async {
    final answer = Completer<void>();
    final store = MemoryTokenStore();
    await store.save(SessionTokens(accessToken: 'old', refreshToken: 'rt', accessExpiresAt: DateTime.utc(2025)));
    adapter = FakeAdapter((o) async {
      if (o.path != '/auth/refresh') return const FakeResponse(200, {'ok': true});
      await answer.future;
      return FakeResponse(200, {
        'access_token': 'new',
        'refresh_token': 'rt2',
        'access_expires_at': DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch,
      });
    });
    client = ApiClient(baseUrl: 'https://x/api/v1', store: store, adapter: adapter);
    final explicit = client.refreshSession();
    final early = ask('/me/home');
    await settle();
    answer.complete();
    expect((await explicit)?.accessToken, 'new');
    expect(await early, isNull);
    expect([for (final r in adapter.requests) r.path], ['/auth/refresh', '/me/home']);
    expect(adapter.requests.last.headers['Authorization'], 'Bearer new');
  });

  group('a refresh answered after the tokens changed hands', () {
    late Completer<FakeResponse> answer;
    late MemoryTokenStore store;
    setUp(() async {
      answer = Completer();
      store = MemoryTokenStore();
      await store.save(const SessionTokens(accessToken: 'old', refreshToken: 'rt'));
      client = ApiClient(baseUrl: 'https://x/api/v1', store: store, adapter: FakeAdapter((_) => answer.future));
    });

    test('signed out: nothing is stored', () async {
      final refresh = failureOf(client.refreshSession());
      await settle();
      await store.clear();
      answer.complete(const FakeResponse(200, {'access_token': 'late', 'refresh_token': 'late'}));
      expect((await refresh)?.code, 'client.errNetwork');
      expect(store.accessToken, isNull);
      expect(await store.mayHaveSession(), isFalse);
    });

    test('a new sign-in: its tokens stay, also when the old session is refused', () async {
      final refresh = failureOf(client.refreshSession());
      await settle();
      await store.save(const SessionTokens(accessToken: 'mine', refreshToken: 'mine'));
      answer.complete(FakeResponse.error(401, 'auth.errSessionRevoked'));
      expect((await refresh)?.code, 'client.errNetwork');
      expect(store.accessToken, 'mine');
    });
  });
}
