import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Who a stored value belongs to, which decides when it goes.
enum LocalScope {
  /// This install (device id, dismissed notices, push registration, the exam proctoring backlog …): survives sign-out and
  /// account deletion. (The proctoring backlog is evidence not yet delivered to the server: signing out must not erase it.)
  global,

  /// Whoever is signed in right now (the outbox): wiped at sign-out and when the session
  /// ends ([LocalStore.clearSession]), so nothing is left for the next person on the device.
  session,

  /// One user's own settings and drafts (class reminders, copied course …): survive sign-out, go when that user's
  /// account is deleted ([LocalStore.clearUser]).
  user,
}

/// A namespaced, versioned storage key.
///
/// Physical form: `uc.v<version>.<g|s|u>.[<userId>.]<name>`. Bumping [version] when a value's format changes keeps
/// old and new apart.
class StoreKey {
  const StoreKey.global(this.name, {this.version = 1}) : scope = LocalScope.global, userId = null;
  const StoreKey.session(this.name, {this.version = 1}) : scope = LocalScope.session, userId = null;
  const StoreKey.user(String this.userId, this.name, {this.version = 1}) : scope = LocalScope.user;

  final LocalScope scope;
  final String name;
  final String? userId;
  final int version;

  String get physical => switch (scope) {
    LocalScope.global => 'uc.v$version.g.$name',
    LocalScope.session => 'uc.v$version.s.$name',
    LocalScope.user => 'uc.v$version.u.$userId.$name',
  };
}

/// The one place the app touches `SharedPreferences` for its own data (the exam drafts and the language
/// preference keep their own keys for now).
///
/// Every method is best effort: storage that is full, blocked or missing reads as empty and writes report `false`.
class LocalStore {
  const LocalStore();

  static final _scoped = RegExp(r'^uc\.v\d+\.([gsu])\.');

  Future<SharedPreferences> get _prefs => SharedPreferences.getInstance();

  Future<String?> getString(StoreKey key) async {
    try {
      final p = await _prefs;
      return p.getString(key.physical);
    } on Object {
      return null;
    }
  }

  /// [fresh] reads the storage itself: `SharedPreferences` answers from what this run read at its start, which another
  /// browser tab may have changed since.
  Future<bool?> getBool(StoreKey key, {bool fresh = false}) async {
    try {
      final p = await _prefs;
      if (fresh) await p.reload();
      return p.getBool(key.physical);
    } on Object {
      return null;
    }
  }

  /// Whether the value is now stored.
  Future<bool> setString(StoreKey key, String value) async {
    try {
      return await (await _prefs).setString(key.physical, value);
    } on Object {
      return false;
    }
  }

  Future<bool> setBool(StoreKey key, bool value) async {
    try {
      return await (await _prefs).setBool(key.physical, value);
    } on Object {
      return false;
    }
  }

  Future<void> remove(StoreKey key) async {
    try {
      await (await _prefs).remove(key.physical);
    } on Object {
      // Nothing to remove.
    }
  }

  /// The names (without scope prefix) of the stored [scope] values whose name starts with [namePrefix].
  Future<List<String>> names(LocalScope scope, String namePrefix, {String? userId, int version = 1}) async {
    try {
      final p = await _prefs;
      final head = switch (scope) {
        LocalScope.global => 'uc.v$version.g.',
        LocalScope.session => 'uc.v$version.s.',
        LocalScope.user => 'uc.v$version.u.$userId.',
      };
      return [
        for (final k in p.getKeys())
          if (k.startsWith('$head$namePrefix')) k.substring(head.length),
      ];
    } on Object {
      return const [];
    }
  }

  /// Removes the [scope] values whose name starts with [namePrefix] (of any version); nothing else of that scope.
  /// For [LocalScope.user], scope removal to [userId] when provided.
  Future<void> clearPrefix(LocalScope scope, String namePrefix, {String? userId}) {
    final tag = switch (scope) {
      LocalScope.global => 'g',
      LocalScope.session => 's',
      LocalScope.user => 'u',
    };
    final owner = scope == LocalScope.user ? (userId != null ? '${RegExp.escape(userId)}\\.' : '[^.]+\\.') : '';
    final head = RegExp('^uc\\.v\\d+\\.$tag\\.$owner${RegExp.escape(namePrefix)}');
    return _removeWhere(head.hasMatch);
  }

  Future<void> _removeWhere(bool Function(String key) test) async {
    try {
      final p = await _prefs;
      for (final k in p.getKeys().where(test).toList()) {
        await p.remove(k);
      }
    } on Object {
      // Nothing to clear.
    }
  }

  /// Sign-out, and a session that ended on its own: every [LocalScope.session] value goes (any version).
  /// [LocalScope.user] and [LocalScope.global] values stay.
  Future<void> clearSession() => _removeWhere((k) {
    final m = _scoped.firstMatch(k);
    return m != null && m.group(1) == 's';
  });

  /// One user's own values ([LocalScope.user]), e.g. when their account is deleted.
  Future<void> clearUser(String userId) => _removeWhere((k) {
    final m = _scoped.firstMatch(k);
    return m != null && m.group(1) == 'u' && k.contains('.u.$userId.');
  });

  /// Everything this app stored under its namespaces: a full reset of the device.
  Future<void> clearAll() => _removeWhere(_scoped.hasMatch);
}

final localStoreProvider = Provider<LocalStore>((ref) => const LocalStore());
