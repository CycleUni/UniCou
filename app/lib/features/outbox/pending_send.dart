import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../activities/activity_models.dart';
import '../attendance/attendance_repository.dart' show GeoPoint;

/// What the student pressed: hand in an exam, submit a question set, answer one question, check in.
enum SendKind { exam, set, answer, checkIn }

/// `waiting` / `sending`: still owed to the server. `delivered`: the server has it. `refused`: the server said no.
/// `reopened`: my time was extended or a make-up granted, so the old paper was not sent. `reset`: a new run.
enum SendState { waiting, sending, delivered, refused, reopened, reset }

/// One press of "hand in" / "submit" / "check in", written down before the first request (SDD §22.47). A resend
/// carries exactly this body and [key], so the server counts it once; whether it still counts is the server's call
/// at the time it receives it — nothing here is a claim about when the student pressed.
class PendingSend {
  const PendingSend({
    required this.kind,
    required this.targetId,
    required this.courseId,
    required this.userId,
    required this.key,
    this.runNo = 0,
    this.answers = const {},
    this.confidence,
    this.reason,
    this.secondVote = false,
    this.position,
    this.deviceId = '',
    this.code,
    this.pressedAt = 0,
    this.savedAt = 0,
    this.endsAt,
    this.auto = false,
  });

  factory PendingSend.fromJson(Map<String, dynamic> j) {
    final p = j['position'];
    return PendingSend(
      kind: SendKind.values.byName(j['kind'] as String),
      targetId: j['target'] as String,
      courseId: j['course'] as String,
      userId: j['user'] as String,
      key: j['key'] as String,
      runNo: (j['run'] as num?)?.toInt() ?? 0,
      answers: {for (final e in Map<String, dynamic>.from(j['answers'] as Map? ?? const {}).entries) e.key: Answer.fromJson(e.value)},
      confidence: j['confidence'] as String?,
      reason: j['reason'] as String?,
      secondVote: j['second_vote'] == true,
      position: p is Map
          ? GeoPoint(lat: (p['lat'] as num).toDouble(), lng: (p['lng'] as num).toDouble(), accuracyM: (p['accuracy_m'] as num).toDouble())
          : null,
      deviceId: j['device'] as String? ?? '',
      code: j['code'] as String?,
      pressedAt: (j['pressed_at'] as num?)?.toInt() ?? 0,
      savedAt: (j['saved_at'] as num?)?.toInt() ?? 0,
      endsAt: (j['ends_at'] as num?)?.toInt(),
      auto: j['auto'] == true,
    );
  }

  final SendKind kind;

  /// Activity id, or attendance sheet id.
  final String targetId;
  final String courseId;
  final String userId;

  /// Idempotency-Key.
  final String key;
  final int runNo;

  /// item id → answer, in the order they are sent (the server hashes the body).
  final Map<String, Answer> answers;

  /// [SendKind.answer], SDD §22.49: how sure the student said they were.
  final String? confidence;

  /// [SendKind.answer], SDD §22.54.3: the one line the student gave.
  final String? reason;

  /// The vote after a peer discussion. It may equal the first vote, so the server holding that answer proves nothing.
  final bool secondVote;
  final GeoPoint? position;
  final String deviceId;
  final String? code;

  /// Server time of the press.
  final int pressedAt;

  /// Device time of the press (only for how old the entry is).
  final int savedAt;

  /// My deadline as it stood at the press.
  final int? endsAt;

  /// Handed in by the countdown, not by the student.
  final bool auto;

  /// Without the position and the attendance code: nothing is sent again once an entry is settled.
  PendingSend scrubbed() => PendingSend(
    kind: kind,
    targetId: targetId,
    courseId: courseId,
    userId: userId,
    key: key,
    runNo: runNo,
    answers: answers,
    confidence: confidence,
    reason: reason,
    secondVote: secondVote,
    pressedAt: pressedAt,
    savedAt: savedAt,
    endsAt: endsAt,
    auto: auto,
  );

  Map<String, Object?> toJson() => {
    'kind': kind.name,
    'target': targetId,
    'course': courseId,
    'user': userId,
    'key': key,
    'run': runNo,
    'answers': {for (final e in answers.entries) e.key: e.value.toJson()},
    'confidence': confidence,
    'reason': reason,
    'second_vote': secondVote,
    'position': position?.toJson(),
    'device': deviceId,
    'code': code,
    'pressed_at': pressedAt,
    'saved_at': savedAt,
    'ends_at': endsAt,
    'auto': auto,
  };
}

class OutboxEntry {
  const OutboxEntry(this.send, this.state, {this.queued = true, this.errorCode, this.verified = false, this.receipt});

  final PendingSend send;
  final SendState state;

  /// Left to the background (false while the page that pressed is still sending, and shows that itself).
  final bool queued;

  /// [SendState.refused]: the server's code.
  final String? errorCode;

  /// [SendState.refused]: we then asked the server and it does not have it.
  final bool verified;

  /// [SendState.delivered]: the server's answer, when there is one (a `CheckInResult` for a check-in).
  final Object? receipt;

  bool get pending => state == SendState.waiting || state == SendState.sending;
}

/// Entries kept over a reload or a killed app (Web `localStorage`), one per activity / sheet. Cleared on sign-out.
class OutboxStore {
  const OutboxStore();

  static const _prefix = 'uc_outbox_';

  static String keyOf(String targetId) => '$_prefix$targetId';

  Future<List<OutboxEntry>> all() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return [for (final k in prefs.getKeys().where((k) => k.startsWith(_prefix))) ?_decode(prefs.getString(k))];
    } on Object {
      return const [];
    }
  }

  Future<OutboxEntry?> load(String targetId) async {
    try {
      return _decode((await SharedPreferences.getInstance()).getString(keyOf(targetId)));
    } on Object {
      return null;
    }
  }

  static OutboxEntry? _decode(String? raw) {
    if (raw == null) return null;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      final state = SendState.values.byName(j['state'] as String);
      return OutboxEntry(
        PendingSend.fromJson(Map<String, dynamic>.from(j['send'] as Map)),
        state == SendState.sending ? SendState.waiting : state,
        errorCode: j['error'] as String?,
        verified: j['verified'] == true,
      );
    } on Object {
      return null;
    }
  }

  Future<void> save(OutboxEntry e) async {
    try {
      await (await SharedPreferences.getInstance()).setString(
        keyOf(e.send.targetId),
        jsonEncode({'send': e.send.toJson(), 'state': e.state.name, 'error': e.errorCode, 'verified': e.verified}),
      );
    } on Object {
      // Best effort: sending goes on from memory.
    }
  }

  Future<void> remove(String targetId) async {
    try {
      await (await SharedPreferences.getInstance()).remove(keyOf(targetId));
    } on Object {
      // Nothing to remove.
    }
  }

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

final outboxStoreProvider = Provider<OutboxStore>((ref) => const OutboxStore());
