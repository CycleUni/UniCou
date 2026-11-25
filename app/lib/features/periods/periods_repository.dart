import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../../core/network/providers.dart';
import 'period_models.dart';

List<Map<String, dynamic>> periodsBody(List<ClassPeriod> periods) => [for (final p in periods) p.toJson()];

/// The school default table as the platform admin sees it (`GET|PUT|DELETE /admin/settings/periods`).
class SchoolPeriods {
  const SchoolPeriods({required this.table, this.updatedAt, this.updatedBy});

  factory SchoolPeriods.fromJson(Map<String, dynamic> j) =>
      SchoolPeriods(table: PeriodTable.fromJson(j), updatedAt: (j['updated_at'] as num?)?.toInt(), updatedBy: j['updated_by'] as String?);

  final PeriodTable table;
  final int? updatedAt;
  final String? updatedBy;
}

/// Class-period tables outside a course (SDD §22.10): the public school default, the personal one and the
/// admin's school setting. Course tables live in CoursesRepository.
class PeriodsRepository {
  PeriodsRepository(this._api);
  final ApiClient _api;

  /// `GET /periods`: the platform default, or the built-in table (source `school` / `default`). With [schoolId]: that
  /// school's table (its own, else the platform default, else built-in).
  Future<PeriodTable> school({String? schoolId}) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/periods', queryParameters: {'school_id': ?schoolId});
    return PeriodTable.fromJson(res.data);
  });

  /// Personal table; answers the user's new effective table.
  Future<PeriodTable> setMine(List<ClassPeriod> periods) => apiCall(() async {
    final res = await _api.dio.put<Map<String, dynamic>>('/me/periods', data: {'periods': periodsBody(periods)});
    return PeriodTable.fromJson(res.data);
  });

  /// Back to the school default (or built-in) table.
  Future<PeriodTable> resetMine() => apiCall(() async {
    final res = await _api.dio.delete<Map<String, dynamic>>('/me/periods');
    return PeriodTable.fromJson(res.data);
  });

  Future<SchoolPeriods> adminGet() => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/admin/settings/periods');
    return SchoolPeriods.fromJson(res.data!);
  });

  /// Refused (400 `fields.periods` = `courses.validation.periodsMeetingOutOfRange`, with `course_count`) when a
  /// course that inherits the school table has a meeting outside the new one.
  Future<SchoolPeriods> adminSet(List<ClassPeriod> periods) => apiCall(() async {
    final res = await _api.dio.put<Map<String, dynamic>>('/admin/settings/periods', data: {'periods': periodsBody(periods)});
    return SchoolPeriods.fromJson(res.data!);
  });

  /// Back to the built-in table; refused like [adminSet].
  Future<SchoolPeriods> adminReset() => apiCall(() async {
    final res = await _api.dio.delete<Map<String, dynamic>>('/admin/settings/periods');
    return SchoolPeriods.fromJson(res.data!);
  });
}

final periodsRepositoryProvider = Provider<PeriodsRepository>((ref) => PeriodsRepository(ref.watch(apiClientProvider)));

final schoolPeriodsProvider = FutureProvider<PeriodTable>((ref) => ref.watch(periodsRepositoryProvider).school(), retry: noRetry);

final adminSchoolPeriodsProvider = FutureProvider<SchoolPeriods>((ref) => ref.watch(periodsRepositoryProvider).adminGet(), retry: noRetry);
