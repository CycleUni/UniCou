import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'token_store.dart';

/// Cookie mode (default on Web, SDD §6.4): the API sets HttpOnly cookies; Dart never sees a token.
/// Same-origin builds can read the non-secret `uc_session` hint; cross-origin builds cannot and simply ask `/me`.
class WebTokenStore implements TokenStore {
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
  Future<void> save(SessionTokens tokens) async => _expires = tokens.accessExpiresAt;

  @override
  Future<bool> refresh(Dio raw) async {
    final t = await postRefresh(raw);
    if (t == null) return false;
    await save(t);
    return true;
  }

  @override
  Future<bool> mayHaveSession() async => !sameOrigin || readCookieHints().split(';').any((c) => c.trim().startsWith('uc_session='));

  @override
  Future<void> clear() async => _expires = null;
}

/// Bearer fallback for cross-site W phase (SDD §6.8.4): memory only, by design.
class MemoryTokenStore implements TokenStore {
  String? _access;
  String? _refresh;
  DateTime? _expires;

  @override
  ClientKind get clientKind => ClientKind.webBearer;

  @override
  String? get accessToken => _access;

  @override
  DateTime? get accessExpiresAt => _expires;

  @override
  Future<void> save(SessionTokens t) async {
    _access = t.accessToken ?? _access;
    _refresh = t.refreshToken ?? _refresh;
    _expires = t.accessExpiresAt ?? _expires;
  }

  @override
  Future<bool> refresh(Dio raw) async {
    if (_refresh == null) return false;
    final t = await postRefresh(raw, refreshToken: _refresh);
    if (t == null) return false;
    await save(t);
    return true;
  }

  @override
  Future<bool> mayHaveSession() async => _refresh != null;

  @override
  Future<void> clear() async => _access = _refresh = _expires = null;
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
  );

  @override
  Future<String?> read(String key) => _storage.read(key: key);
  @override
  Future<void> write(String key, String value) => _storage.write(key: key, value: value);
  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

/// Native apps (SDD §6.1): access in memory, refresh in Keychain / Keystore.
class NativeTokenStore implements TokenStore {
  NativeTokenStore(this._kv);

  static const refreshKey = 'uc_refresh';

  final SecureKeyValue _kv;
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
    _access = t.accessToken ?? _access;
    _expires = t.accessExpiresAt ?? _expires;
    if (t.refreshToken != null) await _kv.write(refreshKey, t.refreshToken!);
  }

  @override
  Future<bool> refresh(Dio raw) async {
    final stored = await _kv.read(refreshKey);
    if (stored == null) return false;
    final t = await postRefresh(raw, refreshToken: stored);
    if (t == null) return false;
    await save(t);
    return true;
  }

  @override
  Future<bool> mayHaveSession() async => await _kv.read(refreshKey) != null;

  @override
  Future<void> clear() async {
    _access = null;
    _expires = null;
    await _kv.delete(refreshKey);
  }
}
