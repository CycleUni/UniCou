import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/core/network/token_store.dart';
import 'package:unicou_app/core/network/token_stores.dart';

class MemoryKv implements SecureKeyValue {
  final Map<String, String> data = {};
  @override
  Future<String?> read(String key) async => data[key];
  @override
  Future<void> write(String key, String value) async => data[key] = value;
  @override
  Future<void> delete(String key) async => data.remove(key);
}

void main() {
  test('native: refresh persists in the secure store; an access token without an expiry stays in memory', () async {
    final kv = MemoryKv();
    final s = NativeTokenStore(kv);
    expect(await s.mayHaveSession(), isFalse);
    await s.save(const SessionTokens(accessToken: 'a', refreshToken: 'r'));
    expect(kv.data, {NativeTokenStore.refreshKey: 'r'});
    expect(s.accessToken, 'a');
    final restarted = NativeTokenStore(kv);
    expect(restarted.accessToken, isNull);
    expect(await restarted.mayHaveSession(), isTrue);
    await restarted.clear();
    expect(kv.data, isEmpty);
    expect(s.clientKind.wire, 'native');
  });

  test('native: the access token is kept with its expiry and loaded on start while still good', () async {
    final t0 = DateTime(2030, 1, 1, 9);
    var now = t0;
    final kv = MemoryKv();
    final s = NativeTokenStore(kv, clock: () => now);
    await s.save(SessionTokens(accessToken: 'a', refreshToken: 'r', accessExpiresAt: t0.add(const Duration(hours: 1))));
    expect(kv.data[NativeTokenStore.accessKey], 'a');

    final soon = NativeTokenStore(kv, clock: () => now);
    now = t0.add(const Duration(minutes: 20));
    expect(await soon.mayHaveSession(), isTrue);
    expect(soon.accessToken, 'a');
    expect(soon.accessExpiresAt, t0.add(const Duration(hours: 1)));

    // Within a minute of its expiry (or past it): dropped, so start-up refreshes.
    now = t0.add(const Duration(minutes: 59, seconds: 30));
    final late = NativeTokenStore(kv, clock: () => now);
    expect(await late.mayHaveSession(), isTrue);
    expect(late.accessToken, isNull);
    expect(kv.data.keys, [NativeTokenStore.refreshKey]);

    await s.clear();
    expect(kv.data, isEmpty);
  });

  test('bearer fallback keeps nothing beyond memory', () async {
    final s = MemoryTokenStore();
    await s.save(const SessionTokens(accessToken: 'a', refreshToken: 'r'));
    expect(await s.mayHaveSession(), isTrue);
    expect(MemoryTokenStore().accessToken, isNull); // a new page load starts empty
    expect(s.clientKind.wire, 'web_bearer');
  });

  test('cookie web: same-origin reads the uc_session hint; cross-origin always asks /me', () async {
    expect(await WebTokenStore(sameOrigin: true, readCookieHints: () => 'a=1; uc_session=1').mayHaveSession(), isTrue);
    expect(await WebTokenStore(sameOrigin: true, readCookieHints: () => 'a=1').mayHaveSession(), isFalse);
    expect(await WebTokenStore(sameOrigin: false, readCookieHints: () => '').mayHaveSession(), isTrue);
    expect(WebTokenStore(sameOrigin: false, readCookieHints: () => '').accessToken, isNull);
  });
}
