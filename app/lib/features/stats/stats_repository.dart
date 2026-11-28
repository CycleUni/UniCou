import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../../core/network/providers.dart';
import 'stats_models.dart';

/// Rows per stats page (the backend's PAGE_LIMIT_MAX): tables load every page so sorting sees all rows.
const statsPageLimit = 100;

/// Default poll delay when a 202 carries no hint.
const statsDefaultRetryAfter = 5;

class StatsRepository {
  StatsRepository(this._api);
  final ApiClient _api;

  /// T-GRD-01, optionally one chapter folder.
  Future<StatsFetch<StudentStat>> students(String cid, {String? folder, String? cursor}) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>(
      '/courses/$cid/stats/students',
      queryParameters: {'limit': statsPageLimit, 'folder': ?folder, 'cursor': ?cursor},
    );
    return _parse(res, (d) => StatsReady(_rows(d, StudentStat.fromJson), nextCursor: d['next_cursor'] as String?));
  });

  /// T-GRD-02: one row per folder; not paged.
  Future<StatsFetch<FolderStat>> folders(String cid) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/courses/$cid/stats/folders');
    return _parse(res, (d) => StatsReady(_rows(d, FolderStat.fromJson), total: (d['roster_count'] as num?)?.toInt()));
  });

  /// T-GRD-04 (and the attendance columns of T-GRD-03).
  Future<StatsFetch<SummaryStat>> summary(String cid, {String? cursor}) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>(
      '/courses/$cid/stats/summary',
      queryParameters: {'limit': statsPageLimit, 'cursor': ?cursor},
    );
    return _parse(
      res,
      (d) => StatsReady(
        _rows(d, SummaryStat.fromJson),
        nextCursor: d['next_cursor'] as String?,
        total: (d['closed_sessions'] as num?)?.toInt(),
      ),
    );
  });

  static List<T> _rows<T>(Map<String, dynamic> d, T Function(Map<String, dynamic>) item) => [
    for (final r in d['results'] as List<dynamic>? ?? const []) item(Map<String, dynamic>.from(r as Map)),
  ];

  /// Large courses answer `202 {status: 'computing', retry_after}` while a queue consumer fills the cache.
  static StatsFetch<T> _parse<T>(Response<Map<String, dynamic>> res, StatsReady<T> Function(Map<String, dynamic>) ready) {
    final d = res.data ?? const <String, dynamic>{};
    if (res.statusCode == 202 || d['status'] == 'computing') {
      final hint = (d['retry_after'] as num?)?.toInt() ?? int.tryParse(res.headers.value('retry-after') ?? '');
      return StatsComputing<T>((hint ?? statsDefaultRetryAfter).clamp(1, 60));
    }
    return ready(d);
  }
}

final statsRepositoryProvider = Provider<StatsRepository>((ref) => StatsRepository(ref.watch(apiClientProvider)));
