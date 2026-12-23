import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../activities/activity_models.dart';

/// A saved, not yet handed-in paper.
class ExamDraft {
  const ExamDraft({required this.userId, required this.runNo, required this.answers, this.savedAt = 0, this.items});

  factory ExamDraft.fromJson(Map<String, dynamic> j) => ExamDraft(
    userId: j['user'] as String? ?? '',
    runNo: (j['run'] as num?)?.toInt() ?? 0,
    savedAt: (j['at'] as num?)?.toInt() ?? 0,
    answers: {
      for (final e in (j['answers'] is Map ? Map<String, dynamic>.from(j['answers'] as Map) : const <String, dynamic>{}).entries)
        e.key: Answer.fromJson(e.value),
    },
    items: j['items'] is List ? [for (final i in j['items'] as List<dynamic>) '$i'] : null,
  );

  /// Whose and which run (a draft of another account or an earlier run is never restored).
  final String userId;
  final int runNo;
  final int savedAt;

  /// item id → answer.
  final Map<String, Answer> answers;

  /// T-EXAM-13 (SDD §22.32.2): the items of my paper when it was saved (null: a draft from before draws). Restoring
  /// also keeps only answers to items the server gives me now.
  final List<String>? items;

  /// The answers that still belong to my paper: items the server gave me now, and (when known) the paper they were
  /// written on.
  Map<String, Answer> answersFor(Iterable<String> paper) {
    final now = paper.toSet();
    final then = items?.toSet();
    return {
      for (final e in answers.entries)
        if (now.contains(e.key) && (then == null || then.contains(e.key))) e.key: e.value,
    };
  }

  Map<String, Object> toJson() => {
    'user': userId,
    'run': runNo,
    'at': savedAt,
    'items': ?items,
    'answers': {for (final e in answers.entries) e.key: e.value.toJson()},
  };
}

/// Exam drafts on this device (SDD §16.8): every change is saved locally, keyed by user id + activity id (two
/// accounts on one device never see each other's answers), restored after a reload or crash and cleared once the
/// paper is handed in. Plain storage (Web `localStorage`), never the secure store; only the signed-in student's
/// own answers.
class ExamDraftStore {
  const ExamDraftStore();

  static const _prefix = 'uc_exam_draft_';

  /// The key of [userId]'s draft of [activityId].
  static String keyOf(String userId, String activityId) => '$_prefix${userId}_$activityId';

  /// Before drafts were keyed by user: the draft itself carries its owner.
  static String _legacyKeyOf(String activityId) => '$_prefix$activityId';

  /// The old single-user key goes once the user's own key holds the draft (never another user's draft).
  static Future<void> _dropLegacy(SharedPreferences prefs, String userId, String activityId) async {
    final old = prefs.getString(_legacyKeyOf(activityId));
    if (old == null) return;
    try {
      if (ExamDraft.fromJson(jsonDecode(old) as Map<String, dynamic>).userId != userId) return;
    } on Object {
      // Unreadable: nobody can use it.
    }
    await prefs.remove(_legacyKeyOf(activityId));
  }

  Future<ExamDraft?> load(String userId, String activityId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(keyOf(userId, activityId));
      if (raw != null) return ExamDraft.fromJson(jsonDecode(raw) as Map<String, dynamic>);
      // A draft written by an earlier version still counts when it is this user's.
      final old = prefs.getString(_legacyKeyOf(activityId));
      if (old == null) return null;
      final draft = ExamDraft.fromJson(jsonDecode(old) as Map<String, dynamic>);
      return draft.userId == userId ? draft : null;
    } on Object {
      return null;
    }
  }

  /// Whether the draft is now on this device (false: storage is full, blocked or unavailable; the caller says so).
  Future<bool> save(String userId, String activityId, ExamDraft draft) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final ok = await prefs.setString(keyOf(userId, activityId), jsonEncode(draft.toJson()));
      if (ok) await _dropLegacy(prefs, userId, activityId);
      return ok;
    } on Object {
      return false;
    }
  }

  Future<void> clear(String userId, String activityId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(keyOf(userId, activityId));
      await _dropLegacy(prefs, userId, activityId);
    } on Object {
      // Nothing to clear.
    }
  }

  /// Removes only [userId]'s drafts on this device (including legacy single-user keys owned by [userId]).
  Future<void> clearForUser(String userId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final userPrefix = '$_prefix${userId}_';
      for (final k in prefs.getKeys().where((k) => k.startsWith(_prefix)).toList()) {
        if (k.startsWith(userPrefix)) {
          await prefs.remove(k);
          continue;
        }
        final raw = prefs.getString(k);
        if (raw == null) continue;
        try {
          final owner = ExamDraft.fromJson(jsonDecode(raw) as Map<String, dynamic>).userId;
          if (owner == userId || owner.isEmpty) await prefs.remove(k);
        } on Object {
          // Corrupt/legacy unowned entry cannot be read by another user; remove it.
          await prefs.remove(k);
        }
      }
    } on Object {
      // Nothing to clear.
    }
  }

  /// Every draft on this device: signing out must not leave a student's answers behind for the next person.
  Future<void> clearAll() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final k in prefs.getKeys().where((k) => k.startsWith(_prefix)).toList()) {
        await prefs.remove(k);
      }
    } on Object {
      // Nothing to clear.
    }
  }
}

final examDraftStoreProvider = Provider<ExamDraftStore>((ref) => const ExamDraftStore());
