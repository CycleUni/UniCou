import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../../core/network/interceptors/idempotency.dart' as idem;
import '../../core/network/providers.dart';
import '../activities/activity_models.dart' show Answer;
import '../exports/export_models.dart';
import 'exam_draft_store.dart';
import 'exam_entry.dart' show ExamEntry;
import 'exam_models.dart';
import 'exam_monitor.dart';
import 'score_correction_models.dart';

/// Scored exam endpoints (SDD §9.2 EXAM): grading, statistics and the score export. Building, playing and
/// handing in reuse the activity endpoints ([ActivitiesRepository]).
class ExamRepository {
  ExamRepository(this._api);
  final ApiClient _api;

  /// What the page before an exam shows; reading it never starts the paper.
  Future<ExamEntry> entry(String aid) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/activities/$aid/exam-entry');
    return ExamEntry.fromJson(res.data!);
  });

  /// Answers of one item (whole class) or one student, every page; settled exams read from D1.
  Future<List<GradeEntry>> responses(String aid, {String? item, String? user}) => apiCall(() async {
    final out = <GradeEntry>[];
    String? cursor;
    do {
      final res = await _api.dio.get<Map<String, dynamic>>(
        '/activities/$aid/responses',
        queryParameters: {'limit': 100, 'item': ?item, 'user': ?user, 'cursor': ?cursor},
      );
      final d = res.data!;
      out.addAll([for (final r in d['results'] as List<dynamic>) GradeEntry.fromJson(Map<String, dynamic>.from(r as Map))]);
      cursor = d['next_cursor'] as String?;
    } while (cursor != null);
    return out;
  });

  /// T-EXAM-05 one answer; [rev] is its `grade_rev` (409 `common.errConflict` when it moved). null clears.
  Future<GradeResult> grade(String responseId, {required double? score, required int rev}) => apiCall(() async {
    final res = await _api.dio.patch<Map<String, dynamic>>('/responses/$responseId/grade', data: {'score': score, 'rev': rev});
    return GradeResult.fromJson(res.data!);
  });

  /// T-EXAM-05 a whole item at once (≤ [gradesBulkMax] rows); rows whose rev moved come back in `conflicts`.
  Future<BulkGradeResult> bulkGrade(
    String aid, {
    required String itemId,
    required List<({String responseId, double? score, int rev})> grades,
  }) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>(
      '/activities/$aid/grades:bulk',
      data: {
        'item_id': itemId,
        'grades': [
          for (final g in grades) {'response_id': g.responseId, 'score': g.score, 'rev': g.rev},
        ],
      },
    );
    return BulkGradeResult.fromJson(res.data!);
  });

  /// T-EXAM-07 (SDD §22.31): sets / changes / removes (null) a text item's key once the exam was played and
  /// rescores the run's automatic scores (hand grades stay). 409 `exam.errKeyWhileOpen` while it is open.
  Future<TextKeyResult> setTextKey(String aid, String itemId, {required String? correctText, required int rev}) => apiCall(() async {
    final res = await _api.dio.put<Map<String, dynamic>>(
      '/activities/$aid/items/$itemId/correct-text',
      data: {'correct_text': correctText, 'rev': rev},
    );
    final d = res.data!;
    return (regraded: (d['regraded'] as num?)?.toInt() ?? 0, keptManual: (d['kept_manual'] as num?)?.toInt() ?? 0);
  });

  /// SDD §22.58: what a correction of one item would do. Writes nothing. [change] is `{op, …key}`.
  Future<CorrectionPreview> previewCorrection(String aid, String itemId, Map<String, Object?> change, List<String> overrideManual) =>
      apiCall(() async {
        final res = await _api.dio.post<Map<String, dynamic>>(
          '/activities/$aid/items/$itemId/corrections:preview',
          data: {'change': change, 'override_manual': overrideManual},
        );
        return CorrectionPreview.fromJson(res.data!);
      });

  /// Applies what was previewed ([digest]); the same [idempotencyKey] applies once.
  Future<void> applyCorrection(
    String aid,
    String itemId, {
    required Map<String, Object?> change,
    required List<String> overrideManual,
    required String reason,
    required String digest,
    required bool acknowledgeFrozen,
    required String idempotencyKey,
  }) => apiCall(() async {
    await _api.dio.post<Map<String, dynamic>>(
      '/activities/$aid/items/$itemId/corrections',
      data: {
        'change': change,
        'override_manual': overrideManual,
        'reason': reason,
        'digest': digest,
        if (acknowledgeFrozen) 'acknowledge_frozen': true,
      },
      options: Options(extra: {idem.idempotencyKey: idempotencyKey}),
    );
  });

  /// The record of an exam's corrections (staff), newest first, and the versions of its published scores.
  Future<({List<ScoreCorrection> results, List<ScoreVersion> versions})> corrections(String aid) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/activities/$aid/corrections');
    return (
      results: [
        for (final r in res.data!['results'] as List<dynamic>? ?? const []) ScoreCorrection.fromJson(Map<String, dynamic>.from(r as Map)),
      ],
      versions: [
        for (final v in res.data!['versions'] as List<dynamic>? ?? const []) scoreVersionFromJson(Map<String, dynamic>.from(v as Map)),
      ],
    );
  });

  /// My own side (student; empty until the exam is revealed): one request for the changes and each question's record.
  Future<MyScores> myScores(String aid) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/activities/$aid/corrections');
    return (
      corrections: [
        for (final r in res.data!['results'] as List<dynamic>? ?? const []) MyCorrection.fromJson(Map<String, dynamic>.from(r as Map)),
      ],
      questions: {
        for (final q in res.data!['questions'] as List<dynamic>? ?? const [])
          (q as Map)['item_id'] as String: MyQuestion.fromJson(Map<String, dynamic>.from(q)),
      },
    );
  });

  /// SDD §22.58.7: ask for a review of one question of my paper.
  Future<void> appeal(String aid, String itemId, {required String category, required String text, required String idempotencyKey}) =>
      apiCall(
        () => _api.dio.post<Map<String, dynamic>>(
          '/activities/$aid/items/$itemId/appeals',
          data: {'category': category, 'text': text},
          options: Options(extra: {idem.idempotencyKey: idempotencyKey}),
        ),
      );

  Future<ExamAppeals> appeals(String aid) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/activities/$aid/appeals');
    return (
      enabled: res.data!['enabled'] != false,
      results: [
        for (final r in res.data!['results'] as List<dynamic>? ?? const []) ExamAppeal.fromJson(Map<String, dynamic>.from(r as Map)),
      ],
    );
  });

  Future<void> answerAppeal(String aid, String id, {required bool accept, required String text}) => apiCall(
    () => _api.dio.patch<Map<String, dynamic>>(
      '/activities/$aid/appeals/$id',
      data: {'decision': accept ? 'accepted' : 'rejected', 'text': text},
    ),
  );

  Future<void> setAppeals(String aid, {required bool enabled}) =>
      apiCall(() => _api.dio.put<Map<String, dynamic>>('/activities/$aid/appeal-settings', data: {'enabled': enabled}));

  /// T-EXAM-06; 409 (`live.errStillOpen` / `live.errSettling`) until the exam is settled.
  Future<ExamStats> stats(String aid) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/activities/$aid/exam-stats');
    return ExamStats.fromJson(res.data!);
  });

  /// Queues an `exam_scores` export (each student's total and per-item scores); poll the course's export history for it.
  Future<ExportJob> exportScores(String cid, String aid, {required String format, required String idempotencyKey, int? version}) =>
      apiCall(() async {
        final res = await _api.dio.post<Map<String, dynamic>>(
          '/courses/$cid/exports',
          data: {
            'kind': 'exam_scores',
            'format': format,
            'params': {'activity_id': aid, 'version_no': ?version},
          },
          options: Options(extra: {idem.idempotencyKey: idempotencyKey}),
        );
        return ExportJob.fromJson(res.data!);
      });

  /// S-EXAM-03: proctoring events of the student's open paper (409 `exam.errMonitorClosed` once closed).
  Future<void> reportMonitor(String aid, Map<String, Object?> body) => apiCall(() async {
    await _api.dio.post<Map<String, dynamic>>('/activities/$aid/monitor-events', data: body);
  });

  /// SDD §22.70: the server's copy of the paper in progress (best effort; [seq] orders the requests). Never retried
  /// here and never shown: the caller ignores a failure.
  /// [base]: the server's draft this one goes on from (null: none known). Is there another one by now, nothing is stored
  /// and that one comes back.
  /// [beatOf]: the monitor's beat of this device goes along (SDD §22.28); [onBeat] when the server took it.
  Future<ExamDraftSaved> saveDraft(
    String aid,
    int seq,
    Map<String, Answer> answers, {
    required int runNo,
    int? base,
    String? beatOf,
    void Function()? onBeat,
  }) => apiCall(() async {
    final res = await _api.dio.put<Map<String, dynamic>>(
      '/activities/$aid/draft',
      data: {
        'seq': seq,
        'base': base,
        'run_no': runNo,
        'answers': [
          for (final e in answers.entries) {'item_id': e.key, 'answer': e.value.toJson()},
        ],
        if (beatOf != null) 'beat': {'device_id': beatOf},
      },
    );
    final j = res.data ?? const {};
    if (j['beat'] == true) onBeat?.call();
    return (
      seq: (j['seq'] as num?)?.toInt() ?? seq,
      rejected: {for (final id in j['rejected'] as List<dynamic>? ?? const []) '$id'},
      newer: j['stale'] == true ? _draftOf(j['draft'], seq: (j['seq'] as num?)?.toInt()) : null,
    );
  });

  /// SDD §22.70: that copy, for going on with a paper on another device. Null: there is none (also once the exam is no
  /// longer open).
  Future<ExamServerDraft?> readDraft(String aid) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/activities/$aid/draft');
    return _draftOf(res.data!['draft']);
  });

  static ExamServerDraft? _draftOf(Object? d, {int? seq}) => d is! Map
      ? null
      : ExamServerDraft(
          seq: (d['seq'] as num?)?.toInt() ?? seq ?? 0,
          answers: {
            for (final a in d['answers'] as List<dynamic>? ?? const [])
              if (a is Map && a['item_id'] is String) a['item_id'] as String: Answer.fromJson(a['answer']),
          },
        );

  /// T-EXAM-14 individual windows of the current run (staff).
  Future<ExamWindowsView> windows(String aid) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/activities/$aid/windows');
    return ExamWindowsView.fromJson(res.data!);
  });

  /// T-EXAM-14: create or change one student's window; [rev] guards a change (409 `common.errConflict`).
  Future<ExamWindow> putWindow(String aid, String userId, ExamWindowInput input, {int? rev}) => apiCall(() async {
    final res = await _api.dio.put<Map<String, dynamic>>('/activities/$aid/windows/$userId', data: {...input.toJson(), 'rev': ?rev});
    return ExamWindow.fromJson(res.data!);
  });

  /// T-EXAM-14: one window for several students (all or none; replaces theirs).
  Future<List<ExamWindow>> bulkWindows(String aid, List<String> userIds, ExamWindowInput input) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>('/activities/$aid/windows:bulk', data: {'user_ids': userIds, ...input.toJson()});
    return [for (final r in res.data!['results'] as List<dynamic>? ?? const []) ExamWindow.fromJson(Map<String, dynamic>.from(r as Map))];
  });

  /// T-EXAM-14: a running window ends at once.
  Future<void> deleteWindow(String aid, String userId) => apiCall(() => _api.dio.delete<void>('/activities/$aid/windows/$userId'));

  /// T-EXAM-09: the proctoring log (feed and per-student totals), live or after the exam closed. `details`: this App knows
  /// every kind of event; without it the server leaves out those that older ones do not.
  Future<MonitorView> monitor(String aid) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/activities/$aid/monitor');
    return MonitorView.fromJson(res.data!);
  });
}

/// What a window sets (T-EXAM-14): extra minutes or a multiplier (one of them), a make-up period (both ends), why.
class ExamWindowInput {
  const ExamWindowInput({this.extraSec, this.multiplierPct, this.makeupStartsAt, this.makeupEndsAt, required this.reason, this.note});

  final int? extraSec;
  final int? multiplierPct;
  final int? makeupStartsAt;
  final int? makeupEndsAt;
  final String reason;
  final String? note;

  Map<String, Object?> toJson() => {
    'extra_sec': extraSec,
    'multiplier_pct': multiplierPct,
    'makeup_starts_at': makeupStartsAt,
    'makeup_ends_at': makeupEndsAt,
    'reason': reason,
    if (note != null && note!.trim().isNotEmpty) 'note': note!.trim(),
  };
}

/// Result of [ExamRepository.setTextKey]: automatic scores recomputed / hand grades kept.
typedef TextKeyResult = ({int regraded, int keptManual});

final examRepositoryProvider = Provider<ExamRepository>((ref) => ExamRepository(ref.watch(apiClientProvider)));
