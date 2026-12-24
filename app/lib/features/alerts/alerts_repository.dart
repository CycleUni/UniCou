import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../../core/network/providers.dart';
import '../../core/realtime/course_changed.dart';
import 'alert_models.dart';

/// Learning alerts (T-ALT-01～05, SDD §22.23).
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

/// Every alert of a course, cleared ones included: the superset the alerts page filters in
/// memory by status and the cleared toggle, so switching those makes no request. The list
/// endpoint returns the whole course at once (no cursor), so the superset is complete and
/// the local filter cannot miss a row. Auto-disposed: leaving the page drops it, and
/// returning re-reads — the entry correction, not a filter switch.
final alertListProvider = FutureProvider.autoDispose.family<AlertList, String>((ref, cid) {
  final repo = ref.watch(alertsRepositoryProvider);
  return ref.read(hintLedgerProvider((cid, 'alerts'))).during(() => repo.list(cid, includeCleared: true));
}, retry: noRetry);
