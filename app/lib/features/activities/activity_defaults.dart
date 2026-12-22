import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_state.dart';
import '../../core/storage/local_store.dart';

/// D33: the teacher's last answering choices for one kind of activity (time limit, anonymous answers, allow changing answers),
/// kept on this device per account, like the attendance defaults keep the last attendance choices.
/// Kinds are kept apart so an exam's 30 minutes never becomes a single question's time.
class ActivityDefaults {
  const ActivityDefaults({this.durationSec, this.anonymous = false, this.allowRevise = false});

  factory ActivityDefaults.fromJson(Map<String, dynamic> j) => ActivityDefaults(
    durationSec: (j['duration_sec'] as num?)?.toInt(),
    anonymous: j['anonymous'] == true,
    allowRevise: j['allow_revise'] == true,
  );

  /// Null = no time limit was chosen last time.
  final int? durationSec;
  final bool anonymous;
  final bool allowRevise;

  Map<String, dynamic> toJson() => {'duration_sec': durationSec, 'anonymous': anonymous, 'allow_revise': allowRevise};
}

StoreKey _key(WidgetRef ref) => switch (ref.read(authStateProvider)) {
  final SignedIn me => StoreKey.user(me.userId, 'activity_defaults'),
  _ => const StoreKey.global('activity_defaults'),
};

Future<Map<String, dynamic>> _all(WidgetRef ref) async {
  try {
    final raw = await const LocalStore().getString(_key(ref));
    if (raw == null) return {};
    final decoded = jsonDecode(raw);
    return decoded is Map ? Map<String, dynamic>.from(decoded) : {};
  } on Object {
    return {};
  }
}

/// The remembered choices for [kind] (`question` / `set` / `exam`), or null when none were saved yet.
Future<ActivityDefaults?> loadActivityDefaults(WidgetRef ref, String kind) async {
  final entry = (await _all(ref))[kind];
  return entry is Map ? ActivityDefaults.fromJson(Map<String, dynamic>.from(entry)) : null;
}

/// Remembers [value] as the starting point of the next new activity of [kind]. Best effort.
Future<void> rememberActivityDefaults(WidgetRef ref, String kind, ActivityDefaults value) async {
  try {
    final all = await _all(ref);
    all[kind] = value.toJson();
    await const LocalStore().setString(_key(ref), jsonEncode(all));
  } on Object {
    // No storage: the next new activity starts from the built-in defaults.
  }
}
