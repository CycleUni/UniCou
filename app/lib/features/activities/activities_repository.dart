import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../../core/network/interceptors/idempotency.dart' as idem;
import '../../core/network/providers.dart';
import '../../shared/paging/paged.dart';
import '../exports/export_models.dart';
import 'activity_models.dart';

/// One drawn version of a numeric question: what a student would read, and the right answer.
typedef NumericSample = ({String prompt, num answer});

/// Question bank and live activity endpoints (SDD §9.2, questions and activities).
class ActivitiesRepository {
  ActivitiesRepository(this._api);
  final ApiClient _api;

  /// [kind] / [openedSince] (epoch ms): the student's exam list and the exams opened today on the live tab.
  Future<Page<Activity>> list(String cid, {String? folder, String? status, String? kind, int? openedSince, String? cursor}) =>
      apiCall(() async {
        final res = await _api.dio.get<Map<String, dynamic>>(
          '/courses/$cid/activities',
          queryParameters: {
            'limit': 30,
            'folder': ?folder,
            'status': ?status,
            'kind': ?kind,
            'opened_since': ?openedSince,
            'cursor': ?cursor,
          },
        );
        return Page.fromJson(res.data!, Activity.fromJson);
      });

  /// Staff: keep the photo answers another year (409 `live.errImagesKeepMax` at the longest time, `live.errImagesExpired`
  /// once they are gone). Returns the new date.
  Future<int> keepImages(String aid) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>('/activities/$aid/keep-images');
    return (res.data!['images_expire_at'] as num).toInt();
  });

  Future<Activity> get(String aid) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/activities/$aid');
    return Activity.fromJson(res.data!);
  });

  /// [idempotencyKey]: the editor form's key (D30), reused on a manual retry so it cannot create twice.
  Future<Activity> create(String cid, ActivityDraft draft, {String? idempotencyKey}) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>(
      '/courses/$cid/activities',
      data: {'kind': draft.kind, ...draft.toJson()},
      options: idem.idempotentCreateOptions(idempotencyKey),
    );
    return Activity.fromJson(res.data!);
  });

  /// Optimistic lock on [rev]: a stale one answers 409 `common.errConflict` (T-QST-06). Once played only
  /// title and folder may change ([content] false).
  /// [items] false leaves the questions out: a reset activity keeps them as they were played.
  Future<Activity> update(String aid, {required int rev, required ActivityDraft draft, bool content = true, bool items = true}) =>
      apiCall(() async {
        final res = await _api.dio.put<Map<String, dynamic>>(
          '/activities/$aid',
          data: {'rev': rev, ...draft.toJson(content: content)}..removeWhere((k, _) => k == 'items' && !items),
        );
        return Activity.fromJson(res.data!);
      });

  /// SDD §22.48.2: misconception tags by option id (null clears one). Works on questions already played.
  Future<Activity> setMisconceptions(String aid, {required int rev, required Map<String, String?> tags}) => apiCall(() async {
    final res = await _api.dio.put<Map<String, dynamic>>(
      '/activities/$aid/misconceptions',
      data: {
        'rev': rev,
        'options': [
          for (final t in tags.entries) {'option_id': t.key, 'misconception': t.value},
        ],
      },
    );
    return Activity.fromJson(res.data!);
  });

  Future<void> delete(String aid) => apiCall(() => _api.dio.delete<void>('/activities/$aid'));

  Future<Activity> duplicate(String aid) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>('/activities/$aid/duplicate', data: const <String, Object?>{});
    return Activity.fromJson(res.data!);
  });

  /// T-LIVE-01/03: first play from `ready`, replay from `closed`. Settling answers 409 `live.errSettling`.
  /// [latestEndAt]: a class end instead of the stored one, for an exam whose time counts from the start; it may answer null
  /// (none). Left out, the stored one counts, and one that is over is refused (`fields.latest_end_at`).
  Future<Map<String, dynamic>> open(
    String aid, {
    int? durationSec,
    bool clearDuration = false,
    bool? allowRevise,
    int? Function()? latestEndAt,
  }) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>(
      '/activities/$aid/open',
      data: {
        if (durationSec != null || clearDuration) 'duration_sec': durationSec,
        'allow_revise': ?allowRevise,
        if (latestEndAt != null) 'latest_end_at': latestEndAt(),
      },
    );
    return res.data!;
  });

  /// T-LIVE-14: `ready` → `scheduled`; the server opens it at [openAt] and, when [closeAt] is given, stops it then.
  Future<void> schedule(String aid, {required DateTime openAt, DateTime? closeAt}) => apiCall(() async {
    await _api.dio.put<Map<String, dynamic>>(
      '/activities/$aid/schedule',
      data: {'open_at': openAt.millisecondsSinceEpoch, 'close_at': closeAt?.millisecondsSinceEpoch},
    );
  });

  /// T-LIVE-14: `scheduled` → `ready`.
  Future<void> unschedule(String aid) => apiCall(() async {
    await _api.dio.delete<Map<String, dynamic>>('/activities/$aid/schedule');
  });

  /// T-LIVE-02: stops accepting; settling continues in the background (`activity.settled`). An exam with students on
  /// extra time only ends the class period (`status: open`, `general_ended_at`); [force] ends everyone's time (T-EXAM-14).
  Future<Map<String, dynamic>> close(String aid, {bool force = false}) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>('/activities/$aid/close', data: {if (force) 'force': true});
    return res.data!;
  });

  /// T-LIVE-03/07/08/09.
  /// [correct]: a quick choice question's key as A–D letters (`[]` clears it); the server re-marks the answers.
  Future<Map<String, dynamic>> patchLive(
    String aid, {
    bool? revealed,
    bool? showNames,
    bool? allowRevise,
    int? extendSec,
    List<String>? correct,
  }) => apiCall(() async {
    final res = await _api.dio.patch<Map<String, dynamic>>(
      '/activities/$aid/live',
      data: {'revealed': ?revealed, 'show_names': ?showNames, 'allow_revise': ?allowRevise, 'extend_sec': ?extendSec, 'correct': ?correct},
    );
    return res.data!;
  });

  /// P1-6: three students' versions of a parametric question, as the server would draw them.
  Future<List<NumericSample>> numericPreview(String cid, String prompt, Map<String, dynamic> numeric) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>('/courses/$cid/numeric-preview', data: {'prompt': prompt, 'numeric': numeric});
    return [
      for (final s in (res.data!['samples'] as List<dynamic>).cast<Map<String, dynamic>>())
        (prompt: s['prompt'] as String, answer: s['answer'] as num),
    ];
  });

  /// Lets guests (no account) answer this question, or stops; answers the code to join with (null when off).
  Future<String?> setPublic(String aid, bool enabled) => apiCall(() async {
    final res = await _api.dio.patch<Map<String, dynamic>>('/activities/$aid/public', data: {'enabled': enabled});
    return res.data!['public_code'] as String?;
  });

  /// How many guests joined this question.
  Future<int> guestCount(String aid) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/activities/$aid/public');
    return (res.data!['guests'] as num).toInt();
  });

  Future<ActivityStats?> stats(String aid) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/activities/$aid/stats');
    final s = res.data!['stats'];
    return s is Map ? ActivityStats.fromJson(Map<String, dynamic>.from(s)) : null;
  });

  Future<ResponsesPage> responses(String aid, {String? item, String? cursor, String view = 'console', int limit = 100}) =>
      apiCall(() async {
        final res = await _api.dio.get<Map<String, dynamic>>(
          '/activities/$aid/responses',
          queryParameters: {'limit': limit, 'item': ?item, 'cursor': ?cursor, 'view': view},
        );
        final d = res.data!;
        return ResponsesPage(
          items: [for (final r in d['results'] as List<dynamic>) ResponseEntry.fromJson(Map<String, dynamic>.from(r as Map))],
          nextCursor: d['next_cursor'] as String?,
          phase: d['phase'] as String? ?? 'open',
          anonymous: d['anonymous'] == true,
        );
      });

  /// S-LIVE-02–05. [idempotencyKey] is made once per answer attempt and reused on every retry (SDD §16.8).
  Future<AnswerReceipt> answer(
    String aid, {
    required String itemId,
    required Answer answer,
    required String idempotencyKey,
    String? confidence,
    String? reason,
  }) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>(
      '/activities/$aid/responses',
      data: {'item_id': itemId, 'answer': answer.toJson(), 'confidence': ?confidence, 'reason': ?reason},
      options: Options(extra: {idem.idempotencyKey: idempotencyKey}),
    );
    return AnswerReceipt.fromJson(res.data!);
  });

  /// My accepted answers — for a group activity, my group's, whoever sent them (S-LIVE-08).
  Future<MyResponse> myResponse(String aid) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/activities/$aid/my-response');
    return MyResponse.fromJson(res.data!);
  });

  /// T-QST-07 / S-LIVE-10: create and open a quick question in one tap (fixed A–D options or a text
  /// answer). [idempotencyKey] makes a retried tap return the same question.
  Future<Activity> quick(
    String cid, {
    String type = 'single',
    String? prompt,
    List<String> correct = const [],
    bool anonymous = false,
    required String idempotencyKey,
  }) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>(
      '/courses/$cid/quick',
      data: {
        'type': type,
        if (prompt != null && prompt.trim().isNotEmpty) 'prompt': prompt.trim(),
        if (correct.isNotEmpty) 'correct': correct,
        if (anonymous) 'anonymous': true,
      },
      options: Options(extra: {idem.idempotencyKey: idempotencyKey}),
    );
    return Activity.fromJson(res.data!);
  });

  /// T-QST-11: the whole question set at once (items left out keep their earlier answer).
  /// [fromDraft] (exams, SDD §22.70): the server's own draft counts, [answers] only when it has none. [changed]: only these
  /// items count from [answers] (left out there: emptied), the others as the server has them.
  Future<SubmissionReceipt> submitSet(
    String aid, {
    required Map<String, Answer> answers,
    required String idempotencyKey,
    bool fromDraft = false,
    List<String>? changed,
  }) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>(
      '/activities/$aid/submission',
      data: {
        'answers': [
          for (final e in answers.entries) {'item_id': e.key, 'answer': e.value.toJson()},
        ],
        if (fromDraft) 'from_draft': true,
        'changed': ?changed,
      },
      options: Options(extra: {idem.idempotencyKey: idempotencyKey}),
    );
    return SubmissionReceipt.fromJson(res.data!);
  });

  /// T-LIVE-11: settled results of [runNo] (default the current run); 409 while it is still open / settling.
  Future<ActivityReview> review(String aid, {int? runNo}) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/activities/$aid/review', queryParameters: {'run_no': ?runNo});
    return ActivityReview.fromJson(res.data!);
  });

  /// T-LIVE-12: queues an `activity_result` export job (202); poll the course's export history for it.
  Future<ExportJob> export(String aid, {String format = 'csv'}) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>('/activities/$aid/export', data: {'format': format});
    return ExportJob.fromJson(res.data!);
  });

  /// T-LIVE-13: clears the records — `closed` → `ready` with run_no + 1 (earlier runs stay readable). An exam with
  /// windows still to come answers 409 `exam.errWindowsPending` unless [confirmWindows] (T-EXAM-14).
  Future<Activity> reset(String aid, {bool confirmWindows = false}) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>('/activities/$aid/reset', data: {if (confirmWindows) 'confirm_windows': true});
    return Activity.fromJson(res.data!);
  });
}

final activitiesRepositoryProvider = Provider<ActivitiesRepository>((ref) => ActivitiesRepository(ref.watch(apiClientProvider)));
