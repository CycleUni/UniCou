import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../../core/network/interceptors/idempotency.dart' as idem;
import '../../core/network/providers.dart';
import '../activities/activity_models.dart';
import 'peer_models.dart';

/// Peer review endpoints (SDD §9.2; T-PEER-01～04, S-PEER-01～02).
class PeerRepository {
  PeerRepository(this._api);
  final ApiClient _api;

  /// T-PEER-01/02: a `peer` activity (no items, individual reviewers).
  /// [idempotencyKey]: the editor form's key (D30), reused on a manual retry so it cannot create twice.
  Future<Activity> create(String cid, PeerDraft draft, {String? idempotencyKey}) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>(
      '/courses/$cid/activities',
      data: {'kind': 'peer', ...draft.toJson()},
      options: idem.idempotentCreateOptions(idempotencyKey),
    );
    return Activity.fromJson(res.data!);
  });

  /// Optimistic lock on [rev]. Mode and criteria are replaced only while never played ([withPeer]).
  Future<Activity> update(String aid, {required int rev, required PeerDraft draft, bool content = true, bool withPeer = true}) =>
      apiCall(() async {
        final res = await _api.dio.put<Map<String, dynamic>>(
          '/activities/$aid',
          data: {
            'rev': rev,
            ...draft.toJson(content: content, withPeer: withPeer),
          },
        );
        return Activity.fromJson(res.data!);
      });

  /// T-PEER-03: the whole set of groups open for rating (naturally idempotent).
  Future<PeerTargetsState> setTargets(String aid, List<String> groupIds) => apiCall(() async {
    final res = await _api.dio.put<Map<String, dynamic>>('/activities/$aid/peer/targets', data: {'group_ids': groupIds});
    return PeerTargetsState.fromJson(res.data!);
  });

  /// S-PEER-01/02: one target, every criterion once. [idempotencyKey] is reused on retries.
  Future<PeerReviewReceipt> review(
    String aid, {
    String? targetGroupId,
    String? targetUserId,
    required List<PeerScore> scores,
    required String idempotencyKey,
  }) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>(
      '/activities/$aid/peer-reviews',
      data: {
        'target_group_id': ?targetGroupId,
        'target_user_id': ?targetUserId,
        'scores': [for (final s in scores) s.toJson()],
      },
      options: Options(extra: {idem.idempotencyKey: idempotencyKey}),
    );
    return PeerReviewReceipt.fromJson(res.data!);
  });

  /// T-PEER-04 (staff): averages, distribution, comments and ranking.
  Future<PeerResults> results(String aid, {bool hideReviewers = false}) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>(
      '/activities/$aid/peer/results',
      queryParameters: {if (hideReviewers) 'hide_reviewers': 'true'},
    );
    return PeerResults.fromJson(res.data!);
  });
}

final peerRepositoryProvider = Provider<PeerRepository>((ref) => PeerRepository(ref.watch(apiClientProvider)));
