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
  test('native: refresh persists in the secure store, access stays in memory', () async {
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
