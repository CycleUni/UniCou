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
/// old and new apart; [legacy] lists the keys older app versions used, which [LocalStore] reads through (moving the
/// value to the new key) so an upgrade never loses what was stored.
class StoreKey {
  const StoreKey.global(this.name, {this.version = 1, this.legacy = const []}) : scope = LocalScope.global, userId = null;
  const StoreKey.session(this.name, {this.version = 1, this.legacy = const []}) : scope = LocalScope.session, userId = null;
  const StoreKey.user(String this.userId, this.name, {this.version = 1, this.legacy = const []}) : scope = LocalScope.user;

  final LocalScope scope;
  final String name;
  final String? userId;
  final int version;
  final List<String> legacy;

  String get physical => switch (scope) {
    LocalScope.global => 'uc.v$version.g.$name',
    LocalScope.session => 'uc.v$version.s.$name',
    LocalScope.user => 'uc.v$version.u.$userId.$name',
  };
}

/// The one place the app touches `SharedPreferences` for its own data (the exam drafts and the language
/// preference keep their own keys for now; see [legacySessionPrefixes]).
///
/// Every method is best effort: storage that is full, blocked or missing reads as empty and writes report `false`.
class LocalStore {
  const LocalStore();

  static final _scoped = RegExp(r'^uc\.v\d+\.([gsu])\.');

  /// Key prefixes older versions used for [LocalScope.session] data. Sign-out wipes them too, so a value that was
  /// never read through after an upgrade cannot outlive the session.
  static const legacySessionPrefixes = ['uc_outbox_'];

  /// Same for [LocalScope.user] data (`course_copy:<user>:…`, `uc_class_reminders[:<user>]`).
  static const legacyUserPrefixes = ['course_copy:', 'uc_class_reminders'];

  Future<SharedPreferences> get _prefs => SharedPreferences.getInstance();

  /// Moves the first legacy value of [key] to its own key (when the new key is empty) and drops the legacy keys.
  Future<void> _adopt(SharedPreferences p, StoreKey key) async {
    for (final old in key.legacy) {
      final v = p.get(old);
      if (v == null) continue;
      if (!p.containsKey(key.physical)) {
        switch (v) {
          case final String s:
            await p.setString(key.physical, s);
          case final bool b:
            await p.setBool(key.physical, b);
          case final int i:
            await p.setInt(key.physical, i);
          case final double d:
            await p.setDouble(key.physical, d);
          case final List<String> l:
            await p.setStringList(key.physical, l);
        }
      }
      await p.remove(old);
    }
  }

  Future<String?> getString(StoreKey key) async {
    try {
      final p = await _prefs;
      await _adopt(p, key);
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
      await _adopt(p, key);
      return p.getBool(key.physical);
    } on Object {
      return null;
    }
  }

  /// Whether the value is now stored.
  Future<bool> setString(StoreKey key, String value) async {
    try {
      final p = await _prefs;
      final ok = await p.setString(key.physical, value);
      for (final old in key.legacy) {
        await p.remove(old);
      }
      return ok;
    } on Object {
      return false;
    }
  }

  Future<bool> setBool(StoreKey key, bool value) async {
    try {
      final p = await _prefs;
      final ok = await p.setBool(key.physical, value);
      for (final old in key.legacy) {
        await p.remove(old);
      }
      return ok;
    } on Object {
      return false;
    }
  }

  /// A value an older version stored under a key of its own (no [StoreKey]), for the one-off migrations that
  /// cannot be a plain read-through.
  Future<String?> readLegacy(String key) async {
    try {
      return (await _prefs).getString(key);
    } on Object {
      return null;
    }
  }

  Future<void> dropLegacy(String key) async {
    try {
      await (await _prefs).remove(key);
    } on Object {
      // Nothing to remove.
    }
  }

  Future<void> remove(StoreKey key) async {
    try {
      final p = await _prefs;
      await p.remove(key.physical);
      for (final old in key.legacy) {
        await p.remove(old);
      }
    } on Object {
      // Nothing to remove.
    }
  }

  /// The names (without scope prefix) of the stored [scope] values whose name starts with [namePrefix], after
  /// adopting the keys that start with [legacyPrefix] (older versions) under `$namePrefix<rest>`.
  Future<List<String>> names(LocalScope scope, String namePrefix, {String? legacyPrefix, String? userId, int version = 1}) async {
    try {
      final p = await _prefs;
      final head = switch (scope) {
        LocalScope.global => 'uc.v$version.g.',
        LocalScope.session => 'uc.v$version.s.',
        LocalScope.user => 'uc.v$version.u.$userId.',
      };
      if (legacyPrefix != null) {
        for (final old in p.getKeys().where((k) => k.startsWith(legacyPrefix)).toList()) {
          final fresh = '$head$namePrefix${old.substring(legacyPrefix.length)}';
          final v = p.getString(old);
          if (v != null && !p.containsKey(fresh)) await p.setString(fresh, v);
          await p.remove(old);
        }
      }
      return [
        for (final k in p.getKeys())
          if (k.startsWith('$head$namePrefix')) k.substring(head.length),
      ];
    } on Object {
      return const [];
    }
  }

  /// Removes the [scope] values whose name starts with [namePrefix] (of any version), and the legacy keys that start with
  /// [legacyPrefix]; nothing else of that scope. For [LocalScope.user], scope removal to [userId] when provided.
  Future<void> clearPrefix(LocalScope scope, String namePrefix, {String? legacyPrefix, String? userId}) {
    final tag = switch (scope) {
      LocalScope.global => 'g',
      LocalScope.session => 's',
      LocalScope.user => 'u',
    };
    final owner = scope == LocalScope.user ? (userId != null ? '${RegExp.escape(userId)}\\.' : '[^.]+\\.') : '';
    final head = RegExp('^uc\\.v\\d+\\.$tag\\.$owner${RegExp.escape(namePrefix)}');
    return _removeWhere((k) => head.hasMatch(k) || (legacyPrefix != null && k.startsWith(legacyPrefix)));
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

  /// Sign-out, and a session that ended on its own: every [LocalScope.session] value goes (any version, and the
  /// keys older versions used). [LocalScope.user] and [LocalScope.global] values stay.
  Future<void> clearSession() => _removeWhere((k) {
    final m = _scoped.firstMatch(k);
    return (m != null && m.group(1) == 's') || legacySessionPrefixes.any(k.startsWith);
  });

  /// One user's own values ([LocalScope.user]), e.g. when their account is deleted.
  Future<void> clearUser(String userId) => _removeWhere((k) {
    final m = _scoped.firstMatch(k);
    return (m != null && m.group(1) == 'u' && k.contains('.u.$userId.')) ||
        k.startsWith('course_copy:$userId:') ||
        k == 'uc_class_reminders:$userId';
  });

  /// Everything this app stored under its namespaces (and the legacy keys): a full reset of the device.
  Future<void> clearAll() => _removeWhere(
    (k) =>
        _scoped.hasMatch(k) ||
        legacySessionPrefixes.any(k.startsWith) ||
        legacyUserPrefixes.any(k.startsWith) ||
        k.startsWith('uc_exam_monitor_') ||
        const {'uc_device_id', 'push.registration', 'uc_notice_dismissed', 'uc_onboarding_hidden'}.contains(k),
  );
}

final localStoreProvider = Provider<LocalStore>((ref) => const LocalStore());
