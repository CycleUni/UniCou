import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../../core/network/interceptors/idempotency.dart' as idem;
import '../../core/network/providers.dart';
import '../../shared/paging/paged.dart';
import 'activity_models.dart';

/// Question bank and live activity endpoints (SDD §9.2 題目與活動).
class ActivitiesRepository {
  ActivitiesRepository(this._api);
  final ApiClient _api;

  Future<Page<Activity>> list(String cid, {String? folder, String? status, String? cursor}) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>(
      '/courses/$cid/activities',
      queryParameters: {'limit': 30, 'folder': ?folder, 'status': ?status, 'cursor': ?cursor},
    );
    return Page.fromJson(res.data!, Activity.fromJson);
  });

  Future<Activity> get(String aid) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/activities/$aid');
    return Activity.fromJson(res.data!);
  });

  Future<Activity> create(String cid, ActivityDraft draft) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>('/courses/$cid/activities', data: {'kind': 'question', ...draft.toJson()});
    return Activity.fromJson(res.data!);
  });

  /// Optimistic lock on [rev]: a stale one answers 409 `common.errConflict` (T-QST-06). Once played only
  /// title and folder may change ([content] false).
  Future<Activity> update(String aid, {required int rev, required ActivityDraft draft, bool content = true}) => apiCall(() async {
    final res = await _api.dio.put<Map<String, dynamic>>(
      '/activities/$aid',
      data: {
        'rev': rev,
        ...draft.toJson(content: content),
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
  Future<Map<String, dynamic>> open(String aid, {int? durationSec, bool clearDuration = false, bool? allowRevise}) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>(
      '/activities/$aid/open',
      data: {if (durationSec != null || clearDuration) 'duration_sec': durationSec, 'allow_revise': ?allowRevise},
    );
    return res.data!;
  });

  /// T-LIVE-02: stops accepting; settling continues in the background (`activity.settled`).
  Future<Map<String, dynamic>> close(String aid) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>('/activities/$aid/close', data: const <String, Object?>{});
    return res.data!;
  });

  /// T-LIVE-03/07/08/09.
  Future<Map<String, dynamic>> patchLive(String aid, {bool? revealed, bool? showNames, bool? allowRevise, int? extendSec}) =>
      apiCall(() async {
        final res = await _api.dio.patch<Map<String, dynamic>>(
          '/activities/$aid/live',
          data: {'revealed': ?revealed, 'show_names': ?showNames, 'allow_revise': ?allowRevise, 'extend_sec': ?extendSec},
        );
        return res.data!;
      });

  /// Ends the current class: closes its playing questions (SDD §10.3.2). Already ended answers 200.
  Future<Map<String, dynamic>> endClassSession(String cid) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>('/courses/$cid/class-sessions/current/end', data: const <String, Object?>{});
    return res.data!;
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

  /// S-LIVE-02～05. [idempotencyKey] is made once per answer attempt and reused on every retry (SDD §16.8).
  Future<AnswerReceipt> answer(String aid, {required String itemId, required Answer answer, required String idempotencyKey}) =>
      apiCall(() async {
        final res = await _api.dio.post<Map<String, dynamic>>(
          '/activities/$aid/responses',
          data: {'item_id': itemId, 'answer': answer.toJson()},
          options: Options(extra: {idem.idempotencyKey: idempotencyKey}),
        );
        return AnswerReceipt.fromJson(res.data!);
      });

  Future<List<MyAnswer>> myResponse(String aid) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/activities/$aid/my-response');
    return [for (final r in res.data!['results'] as List<dynamic>) MyAnswer.fromJson(Map<String, dynamic>.from(r as Map))];
  });
}

final activitiesRepositoryProvider = Provider<ActivitiesRepository>((ref) => ActivitiesRepository(ref.watch(apiClientProvider)));
