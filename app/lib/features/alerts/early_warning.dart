/// Early-warning draft and tutor hand-off sheet (P1-28, SDD §22.60). Staff only: nothing here reaches a student.
library;

import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../../core/network/providers.dart';

int _int(Object? v) => v is num ? v.toInt() : 0;

/// One record behind a reason: an attendance sheet, a closed activity or an assignment.
class EvidenceRecord {
  const EvidenceRecord({required this.type, required this.title, required this.at});

  factory EvidenceRecord.fromJson(Map<String, dynamic> j) =>
      EvidenceRecord(type: j['type'] as String, title: j['title'] as String? ?? '', at: _int(j['at']));

  final String type;
  final String title;
  final int at;
}

class WarningReason {
  const WarningReason({required this.rule, required this.value, required this.threshold, required this.recordCount, required this.records});

  factory WarningReason.fromJson(Map<String, dynamic> j) => WarningReason(
    rule: j['rule'] as String,
    value: (j['value'] as num?)?.toDouble() ?? 0,
    threshold: (j['threshold'] as num?)?.toDouble() ?? 0,
    recordCount: _int(j['record_count']),
    records: [for (final r in j['records'] as List<dynamic>? ?? const []) EvidenceRecord.fromJson(Map<String, dynamic>.from(r as Map))],
  );

  final String rule;
  final double value;
  final double threshold;

  /// All the records; [records] holds the newest of them.
  final int recordCount;
  final List<EvidenceRecord> records;
}

class WarningStudent {
  const WarningStudent({
    required this.userId,
    required this.displayName,
    required this.reasons,
    required this.newRules,
    this.studentNo,
    this.decision,
    this.note,
    this.decidedAt,
    this.decidedByName,
  });

  factory WarningStudent.fromJson(Map<String, dynamic> j) => WarningStudent(
    userId: j['user_id'] as String,
    displayName: j['display_name'] as String? ?? '',
    studentNo: j['student_no'] as String?,
    decision: j['decision'] as String?,
    note: j['note'] as String?,
    decidedAt: (j['decided_at'] as num?)?.toInt(),
    decidedByName: j['decided_by_name'] as String?,
    reasons: [for (final r in j['reasons'] as List<dynamic>? ?? const []) WarningReason.fromJson(Map<String, dynamic>.from(r as Map))],
    newRules: [for (final r in j['new_rules'] as List<dynamic>? ?? const []) r as String],
  );

  final String userId;
  final String displayName;
  final String? studentNo;

  /// `confirmed`, `excluded`, or null while the teacher has not decided.
  final String? decision;
  final String? note;
  final int? decidedAt;
  final String? decidedByName;
  final List<WarningReason> reasons;
  final List<String> newRules;

  String get label => [?studentNo, displayName].join(' ');

  WarningStudent withNewRules(List<String> rules) => WarningStudent(
    userId: userId,
    displayName: displayName,
    studentNo: studentNo,
    decision: decision,
    note: note,
    decidedAt: decidedAt,
    decidedByName: decidedByName,
    reasons: reasons,
    newRules: rules,
  );
}

class WarningDraft {
  const WarningDraft({required this.enabled, required this.students, this.week});

  factory WarningDraft.fromJson(Map<String, dynamic> j) => WarningDraft(
    enabled: j['enabled'] != false,
    week: (j['week'] as num?)?.toInt(),
    students: [for (final s in j['students'] as List<dynamic>? ?? const []) WarningStudent.fromJson(Map<String, dynamic>.from(s as Map))],
  );

  final bool enabled;

  /// Weeks since the course's first record; null before there is any.
  final int? week;
  final List<WarningStudent> students;

  /// The draft with [s] in place of the student of the same id.
  WarningDraft withStudent(WarningStudent s) =>
      WarningDraft(enabled: enabled, week: week, students: [for (final o in students) o.userId == s.userId ? s : o]);
}

class EarlyWarningRepository {
  EarlyWarningRepository(this._api);
  final ApiClient _api;

  Future<WarningDraft> draft(String cid) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/courses/$cid/early-warning');
    return WarningDraft.fromJson(res.data!);
  });

  /// [decision] null takes it back; [note] null leaves the note as it is, empty clears it. Returns the student as stored.
  Future<WarningStudent> decide(String cid, String userId, String? decision, {String? note}) => apiCall(() async {
    final res = await _api.dio.put<Map<String, dynamic>>(
      '/courses/$cid/early-warning/$userId',
      data: {'decision': decision, 'note': ?note},
    );
    return WarningStudent.fromJson(res.data!);
  });

  /// The tutor hand-off sheet (CSV) of the confirmed students.
  Future<Uint8List> handoff(String cid) => apiCall(() async {
    final res = await _api.dio.post<List<int>>('/courses/$cid/early-warning/handoff', options: Options(responseType: ResponseType.bytes));
    return Uint8List.fromList(res.data!);
  });
}

final earlyWarningRepositoryProvider = Provider<EarlyWarningRepository>((ref) => EarlyWarningRepository(ref.watch(apiClientProvider)));

final earlyWarningProvider = AsyncNotifierProvider.autoDispose.family<EarlyWarningController, WarningDraft, String>(
  EarlyWarningController.new,
  retry: noRetry,
);

/// The draft of one course. A decision updates its student in place from the reply, without reading the draft again.
class EarlyWarningController extends AsyncNotifier<WarningDraft> {
  EarlyWarningController(this.courseId);
  final String courseId;

  @override
  Future<WarningDraft> build() => ref.watch(earlyWarningRepositoryProvider).draft(courseId);

  Future<void> decide(WarningStudent s, String? decision, {String? note}) async {
    final stored = await ref.read(earlyWarningRepositoryProvider).decide(courseId, s.userId, decision, note: note);
    final draft = state.value;
    if (draft == null) return;
    // A note edit keeps the decision, and its reply does not work the rules out again: keep what the draft knew of new ones.
    final noteOnly = stored.decision != null && stored.decision == s.decision;
    state = AsyncData(draft.withStudent(noteOnly ? stored.withNewRules(s.newRules) : stored));
  }
}
