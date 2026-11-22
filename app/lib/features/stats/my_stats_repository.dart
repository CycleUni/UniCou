import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../../core/network/providers.dart';

int _int(Object? v) => v is num ? v.toInt() : 0;
double? _rate(Object? v) => v is num ? v.toDouble() : null;

/// One chapter folder of S-GRD-01 (null id/name: activities outside any folder).
class MyFolderStat {
  const MyFolderStat({
    this.folderId,
    this.folderName,
    this.totalItems = 0,
    this.answered = 0,
    this.correct = 0,
    this.answerRate,
    this.correctRate,
  });

  factory MyFolderStat.fromJson(Map<String, dynamic> j) => MyFolderStat(
    folderId: j['folder_id'] as String?,
    folderName: j['folder_name'] as String?,
    totalItems: _int(j['total_items']),
    answered: _int(j['answered']),
    correct: _int(j['correct']),
    answerRate: _rate(j['answer_rate']),
    correctRate: _rate(j['correct_rate']),
  );

  final String? folderId;
  final String? folderName;
  final int totalItems;
  final int answered;
  final int correct;
  final double? answerRate;
  final double? correctRate;
}

/// `GET /courses/{cid}/me/stats` (S-GRD-01): the student's own answering and attendance, closed units only.
/// Rates are 0..1, or null when the denominator is 0.
class MyStats {
  const MyStats({
    this.totalItems = 0,
    this.answered = 0,
    this.correct = 0,
    this.answerRate,
    this.correctRate,
    this.closedSessions = 0,
    this.onTime = 0,
    this.late = 0,
    this.absent = 0,
    this.leave = 0,
    this.attendanceRate,
    this.folders = const [],
  });

  factory MyStats.fromJson(Map<String, dynamic> j) => MyStats(
    totalItems: _int(j['total_items']),
    answered: _int(j['answered']),
    correct: _int(j['correct']),
    answerRate: _rate(j['answer_rate']),
    correctRate: _rate(j['correct_rate']),
    closedSessions: _int(j['closed_sessions']),
    onTime: _int(j['on_time']),
    late: _int(j['late']),
    absent: _int(j['absent']),
    leave: _int(j['leave']),
    attendanceRate: _rate(j['attendance_rate']),
    folders: [for (final f in j['folders'] as List<dynamic>? ?? const []) MyFolderStat.fromJson(Map<String, dynamic>.from(f as Map))],
  );

  final int totalItems;
  final int answered;
  final int correct;
  final double? answerRate;
  final double? correctRate;
  final int closedSessions;
  final int onTime;
  final int late;
  final int absent;
  final int leave;
  final double? attendanceRate;
  final List<MyFolderStat> folders;

  bool get isEmpty => totalItems == 0 && closedSessions == 0;
}

class MyStatsRepository {
  MyStatsRepository(this._api);
  final ApiClient _api;

  /// 403 `courses.errHistoryDisabled` when the course turned student history off (D-19).
  Future<MyStats> fetch(String cid) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/courses/$cid/me/stats');
    return MyStats.fromJson(res.data!);
  });
}

final myStatsRepositoryProvider = Provider<MyStatsRepository>((ref) => MyStatsRepository(ref.watch(apiClientProvider)));

final myStatsProvider = FutureProvider.autoDispose.family<MyStats, String>(
  (ref, cid) => ref.watch(myStatsRepositoryProvider).fetch(cid),
  retry: noRetry,
);
