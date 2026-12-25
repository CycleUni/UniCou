import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../activities/activity_models.dart';

bool sameAnswer(Answer? a, Answer? b) => a == null || b == null ? a == b : jsonEncode(a.toJson()) == jsonEncode(b.toJson());

bool sameAnswers(Map<String, Answer> a, Map<String, Answer> b) =>
    a.length == b.length && a.entries.every((e) => sameAnswer(e.value, b[e.key]));

/// An answer sent with [seq] of which it was never heard whether it arrived, as its [answerMark]: a day without a connection
/// can leave many, and essays would fill the storage.
typedef ExamTry = ({int seq, String mark});

/// Tells one answer from another; empty for none (emptied).
String answerMark(Answer? a) => a == null ? '' : base64Encode(sha256.convert(utf8.encode(jsonEncode(a.toJson()))).bytes.sublist(0, 12));

/// Whether [here] was changed on this device since the server's draft it knows ([known]), or may be: something else was
/// sent since ([tries]) and can be what the server has now.
bool changedHere(Answer? here, Answer? known, List<ExamTry>? tries) =>
    !sameAnswer(here, known) || (tries ?? const []).any((t) => t.mark != answerMark(here));

/// [changedHere] for any question of the paper.
bool anyChangedHere(Map<String, Answer> here, Map<String, Answer> known, Map<String, List<ExamTry>> tried) =>
    {...here.keys, ...known.keys, ...tried.keys}.any((id) => changedHere(here[id], known[id], tried[id]));

/// A saved, not yet handed-in paper.
class ExamDraft {
  const ExamDraft({
    required this.userId,
    required this.runNo,
    required this.answers,
    this.savedAt = 0,
    this.items,
    this.marks = const {},
    this.page = 0,
    this.seq,
    this.synced,
    this.tried = const {},
  });

  factory ExamDraft.fromJson(Map<String, dynamic> j) => ExamDraft(
    userId: j['user'] as String? ?? '',
    runNo: (j['run'] as num?)?.toInt() ?? 0,
    savedAt: (j['at'] as num?)?.toInt() ?? 0,
    answers: {
      for (final e in (j['answers'] is Map ? Map<String, dynamic>.from(j['answers'] as Map) : const <String, dynamic>{}).entries)
        e.key: Answer.fromJson(e.value),
    },
    items: j['items'] is List ? [for (final i in j['items'] as List<dynamic>) '$i'] : null,
    marks: j['marks'] is List ? (j['marks'] as List<dynamic>).whereType<String>().toSet() : const {},
    page: switch (j['page']) {
      final int p when p > 0 => p,
      _ => 0,
    },
    seq: (j['seq'] as num?)?.toInt(),
    synced: j['sent'] == true
        ? _answers(j['answers'])
        : j['synced'] is Map
        ? _answers(j['synced'])
        : null,
    tried: {
      if (j['tried'] case final Map<dynamic, dynamic> t)
        for (final e in t.entries)
          if (e.value case final List<dynamic> tries)
            '${e.key}': [
              for (final x in tries)
                if (x case [final int seq, final String mark]) (seq: seq, mark: mark),
            ],
    },
  );

  static Map<String, Answer> _answers(Object? v) => {
    if (v is Map)
      for (final e in v.entries) '${e.key}': Answer.fromJson(e.value),
  };

  /// Whose and which run (a draft of another account or an earlier run is never restored).
  final String userId;
  final int runNo;
  final int savedAt;

  /// item id → answer.
  final Map<String, Answer> answers;

  /// T-EXAM-13 (SDD §22.32.2): the items of my paper when it was saved (null: a draft from before draws). Restoring
  /// also keeps only answers to items the server gives me now.
  final List<String>? items;

  /// Where the student was: the questions marked to come back to (item ids) and the page, from 0. Kept on this device
  /// only, also when nothing was answered.
  final Set<String> marks;
  final int page;

  /// The server's draft as this device last knew it (SDD §22.70): its `seq`, and its answers. What is different here was
  /// changed here since. Null: none known.
  final int? seq;
  final Map<String, Answer>? synced;

  /// Per question what was sent since [seq] without hearing whether it arrived, oldest first: any of it can be what the
  /// server has.
  final Map<String, List<ExamTry>> tried;

  ExamDraft at(int? seq, Map<String, Answer>? synced, Map<String, List<ExamTry>> tried) => ExamDraft(
    userId: userId,
    runNo: runNo,
    savedAt: savedAt,
    answers: answers,
    items: items,
    marks: marks,
    page: page,
    seq: seq,
    synced: synced,
    tried: tried,
  );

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
    if (marks.isNotEmpty) 'marks': marks.toList(),
    if (page > 0) 'page': page,
    'seq': ?seq,
    if (synced case final known?)
      if (sameAnswers(known, answers)) 'sent': true else 'synced': {for (final e in known.entries) e.key: e.value.toJson()},
    if (tried.isNotEmpty)
      'tried': {
        for (final e in tried.entries)
          e.key: [
            for (final t in e.value) [t.seq, t.mark],
          ],
      },
  };
}

/// The server's copy of a paper in progress (SDD §22.70), from whichever device saved last.
class ExamServerDraft {
  const ExamServerDraft({required this.seq, required this.answers});

  final int seq;

  /// item id → answer, as the server has them: whether they fit the paper is for the page to say.
  final Map<String, Answer> answers;
}

/// What the server said to a draft sent: stored with [seq] (it can be higher than the one sent), without the answers of
/// [rejected] (item ids); or not at all, as it holds the [newer] draft of another device.
typedef ExamDraftSaved = ({int seq, Set<String> rejected, ExamServerDraft? newer});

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
