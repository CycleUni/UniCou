import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../../core/network/providers.dart';
import 'alert_models.dart';

/// Learning alerts (T-ALT-01～05, SDD §22.20).
class AlertsRepository {
  AlertsRepository(this._api);
  final ApiClient _api;

  Future<AlertSettings> settings(String cid) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/courses/$cid/alert-settings');
    return AlertSettings.fromJson(res.data!);
  });

  /// 409 `common.errConflict` when someone else saved first.
  Future<AlertSettings> saveSettings(String cid, AlertSettings s) => apiCall(() async {
    final res = await _api.dio.put<Map<String, dynamic>>('/courses/$cid/alert-settings', data: s.toJson());
    return AlertSettings.fromJson(res.data!);
  });

  /// [status] null = every status; cleared alerts (the student is back on track) only with [includeCleared].
  Future<AlertList> list(String cid, {String? status, bool includeCleared = false}) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>(
      '/courses/$cid/alerts',
      queryParameters: {'status': ?status, if (includeCleared) 'include_cleared': '1'},
    );
    return AlertList.fromJson(res.data!);
  });

  Future<LearningAlert> update(String cid, LearningAlert a, {String? status, String? note}) => apiCall(() async {
    final res = await _api.dio.patch<Map<String, dynamic>>(
      '/courses/$cid/alerts/${a.id}',
      data: {'rev': a.rev, 'status': ?status, 'note': ?note},
    );
    return LearningAlert.fromJson(res.data!);
  });

  /// One per alert episode: 409 `alerts.errCareAlreadySent`; `alerts.errNoDevice` when the student cannot get it.
  Future<LearningAlert> care(String cid, String alertId, String message) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>('/courses/$cid/alerts/$alertId/care', data: {'message': message});
    return LearningAlert.fromJson(res.data!);
  });
}

final alertsRepositoryProvider = Provider<AlertsRepository>((ref) => AlertsRepository(ref.watch(apiClientProvider)));

/// Key: (course id, status filter or null for all, include cleared).
final alertListProvider = FutureProvider.autoDispose.family<AlertList, (String, String?, bool)>(
  (ref, k) => ref.watch(alertsRepositoryProvider).list(k.$1, status: k.$2, includeCleared: k.$3),
  retry: noRetry,
);
