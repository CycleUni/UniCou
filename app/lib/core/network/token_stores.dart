import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'token_store.dart';

/// Cookie mode (default on Web, SDD §6.4): the API sets HttpOnly cookies; Dart never sees a token.
/// Same-origin builds can read the non-secret `uc_session` hint; cross-origin builds cannot and simply ask `/me`.
class WebTokenStore with LateRefresh implements TokenStore {
  WebTokenStore({required this.sameOrigin, required this.readCookieHints});

  final bool sameOrigin;

  /// `document.cookie` on Web; injected so tests can fake it.
  final String Function() readCookieHints;

  DateTime? _expires;

  @override
  ClientKind get clientKind => ClientKind.web;

  @override
  String? get accessToken => null;

  @override
  DateTime? get accessExpiresAt => _expires;

  @override
  Future<void> save(SessionTokens tokens) async {
    changing();
    _expires = tokens.accessExpiresAt;
  }

  @override
  Future<SessionTokens?> refresh(Dio raw) => storeRefreshed(() => postRefresh(raw));

  @override
  Future<bool> mayHaveSession() async => !sameOrigin || readCookieHints().split(';').any((c) => c.trim().startsWith('uc_session='));

  @override
  Future<void> clear() async {
    changing();
    _expires = null;
  }
}

/// Tokens in memory only: the demo, whose backend lives in the page, and tests.
class MemoryTokenStore with LateRefresh implements TokenStore {
  String? _access;
  String? _refresh;
  DateTime? _expires;

  @override
  ClientKind get clientKind => ClientKind.native;

  @override
  String? get accessToken => _access;

  @override
  DateTime? get accessExpiresAt => _expires;

  @override
  Future<void> save(SessionTokens t) async {
    changing();
    _access = t.accessToken ?? _access;
    _refresh = t.refreshToken ?? _refresh;
    _expires = t.accessExpiresAt ?? _expires;
  }

  @override
  Future<SessionTokens?> refresh(Dio raw) async {
    if (_refresh == null) return null;
    return storeRefreshed(() => postRefresh(raw, refreshToken: _refresh));
  }

  @override
  Future<bool> mayHaveSession() async => _refresh != null;

  @override
  Future<void> clear() async {
    changing();
    _access = _refresh = _expires = null;
  }
}

/// Minimal key-value contract over flutter_secure_storage, so tests can run without a keystore.
abstract class SecureKeyValue {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class FlutterSecureKeyValue implements SecureKeyValue {
  const FlutterSecureKeyValue();

  static const _storage = FlutterSecureStorage(
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock_this_device),
    aOptions: AndroidOptions(),
    // The Mac's login Keychain (encrypted, unlocked with the account): the data protection one needs a build with a
    // provisioning profile (docs/02-SDD.md §22.83).
    mOptions: MacOsOptions(accessibility: KeychainAccessibility.first_unlock_this_device, usesDataProtectionKeychain: false),
  );

  @override
  Future<String?> read(String key) => _storage.read(key: key);
  @override
  Future<void> write(String key, String value) => _storage.write(key: key, value: value);
  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

/// Native apps (SDD §6.1): access and refresh in Keychain / Keystore (Windows: a file only
/// this Windows user can decrypt, DPAPI). The access token is kept too, so opening the
/// App within its hour (ACCESS_TTL_NATIVE) goes straight to the API instead of refreshing first; an expired one is
/// dropped on load. The server still checks the account and this device's session on every request.
class NativeTokenStore with LateRefresh implements TokenStore {
  NativeTokenStore(this._kv, {DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  static const refreshKey = 'uc_refresh';
  static const accessKey = 'uc_access';
  static const accessExpiresKey = 'uc_access_exp';

  /// A stored access token this close to its expiry is not worth using: the first request would refresh anyway.
  static const loadMargin = Duration(minutes: 1);

  final SecureKeyValue _kv;
  final DateTime Function() _clock;
  String? _access;
  DateTime? _expires;

  @override
  ClientKind get clientKind => ClientKind.native;

  @override
  String? get accessToken => _access;

  @override
  DateTime? get accessExpiresAt => _expires;

  @override
  Future<void> save(SessionTokens t) async {
    final latest = changing();
    _access = t.accessToken ?? _access;
    _expires = t.accessExpiresAt ?? _expires;
    if (t.refreshToken != null) await _kv.write(refreshKey, t.refreshToken!);
    // Signed out meanwhile: the keystore has just been emptied.
    if (!latest()) return;
    if (t.accessToken != null && t.accessExpiresAt != null) {
      await _kv.write(accessKey, t.accessToken!);
      await _kv.write(accessExpiresKey, '${t.accessExpiresAt!.millisecondsSinceEpoch}');
    }
  }

  @override
  Future<SessionTokens?> refresh(Dio raw) => storeRefreshed(() async {
    final stored = await _kv.read(refreshKey);
    return stored == null ? null : postRefresh(raw, refreshToken: stored);
  });

  /// Also loads a stored access token that is still good (app start calls this first).
  @override
  Future<bool> mayHaveSession() async {
    if (await _kv.read(refreshKey) == null) return false;
    if (_access == null) {
      final access = await _kv.read(accessKey);
      final exp = int.tryParse(await _kv.read(accessExpiresKey) ?? '');
      if (access != null && exp != null && DateTime.fromMillisecondsSinceEpoch(exp).isAfter(_clock().add(loadMargin))) {
        _access = access;
        _expires = DateTime.fromMillisecondsSinceEpoch(exp);
      } else if (access != null || exp != null) {
        await _kv.delete(accessKey);
        await _kv.delete(accessExpiresKey);
      }
    }
    return true;
  }

  @override
  Future<void> clear() async {
    changing();
    _access = null;
    _expires = null;
    await _kv.delete(refreshKey);
    await _kv.delete(accessKey);
    await _kv.delete(accessExpiresKey);
  }
}
