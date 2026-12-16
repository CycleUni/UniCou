import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../../core/network/providers.dart';

/// `GET /activities/{aid}/reasons` (SDD §22.54.3): never says who wrote a reason.
class ReasonsReport {
  const ReasonsReport({this.supported = false, this.enabled = false, this.count, this.minimum = 3, this.reasons = const []});

  factory ReasonsReport.fromJson(Map<String, dynamic> j) => ReasonsReport(
    supported: j['supported'] == true,
    enabled: j['enabled'] == true,
    count: (j['count'] as num?)?.toInt(),
    minimum: (j['minimum'] as num?)?.toInt() ?? 3,
    reasons: [
      for (final r in (j['results'] as List<dynamic>? ?? const []))
        (text: (r as Map)['reason'] as String? ?? '', optionIds: (r['option_ids'] as List<dynamic>?)?.cast<String>()),
    ],
  );

  final bool supported;
  final bool enabled;

  /// null until the question is closed.
  final int? count;
  final int minimum;

  /// `optionIds` is null when naming the choice could point at who wrote it.
  final List<({String text, List<String>? optionIds})> reasons;
}

class ReasonsRepository {
  ReasonsRepository(this._api);
  final ApiClient _api;

  Future<ReasonsReport> report(String aid) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/activities/$aid/reasons');
    return ReasonsReport.fromJson(res.data!);
  });

  Future<void> setAsking(String aid, bool on) => apiCall(() async {
    await _api.dio.put<Map<String, dynamic>>('/activities/$aid/reasons', data: {'enabled': on});
  });
}

final reasonsRepositoryProvider = Provider((ref) => ReasonsRepository(ref.watch(apiClientProvider)));
