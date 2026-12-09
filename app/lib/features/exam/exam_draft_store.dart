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

/// Exam drafts on this device (SDD §16.8): every change is saved locally, keyed by activity id, restored
/// after a reload or crash and cleared once the paper is handed in. Plain storage (Web `localStorage`),
/// never the secure store; only the signed-in student's own answers.
class ExamDraftStore {
  const ExamDraftStore();

  static const _prefix = 'uc_exam_draft_';

  static String keyOf(String activityId) => '$_prefix$activityId';

  Future<ExamDraft?> load(String activityId) async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(keyOf(activityId));
      if (raw == null) return null;
      return ExamDraft.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } on Object {
      return null;
    }
  }

  Future<void> save(String activityId, ExamDraft draft) async {
    try {
      await (await SharedPreferences.getInstance()).setString(keyOf(activityId), jsonEncode(draft.toJson()));
    } on Object {
      // Best effort: answering goes on without the local copy.
    }
  }

  Future<void> clear(String activityId) async {
    try {
      await (await SharedPreferences.getInstance()).remove(keyOf(activityId));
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
