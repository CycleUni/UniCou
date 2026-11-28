/// Grade statistics (T-GRD-01～04, SDD §9.2 GRD). Rates are 0..1, or null when the denominator is 0.
library;

int _int(Object? v) => v is num ? v.toInt() : 0;
int? _intOrNull(Object? v) => v is num ? v.toInt() : null;
double? _rate(Object? v) => v is num ? v.toDouble() : null;

/// `GET /courses/{cid}/stats/students` row (T-GRD-01). Anonymous activities are not attributed (D-05).
class StudentStat {
  const StudentStat({
    required this.userId,
    required this.displayName,
    this.studentNo,
    this.seatNo,
    this.totalItems = 0,
    this.answered = 0,
    this.correct = 0,
    this.answerRate,
    this.correctRate,
  });

  factory StudentStat.fromJson(Map<String, dynamic> j) => StudentStat(
    userId: j['user_id'] as String,
    displayName: j['display_name'] as String? ?? '',
    studentNo: j['student_no'] as String?,
    seatNo: _intOrNull(j['seat_no']),
    totalItems: _int(j['total_items']),
    answered: _int(j['answered']),
    correct: _int(j['correct']),
    answerRate: _rate(j['answer_rate']),
    correctRate: _rate(j['correct_rate']),
  );

  final String userId;
  final String displayName;
  final String? studentNo;
  final int? seatNo;
  final int totalItems;
  final int answered;
  final int correct;
  final double? answerRate;
  final double? correctRate;

  String get label => [?studentNo, displayName].join(' ');
}

/// `GET /courses/{cid}/stats/summary` row (T-GRD-04): answering plus attendance over closed sheets.
class SummaryStat extends StudentStat {
  const SummaryStat({
    required super.userId,
    required super.displayName,
    super.studentNo,
    super.seatNo,
    super.totalItems,
    super.answered,
    super.correct,
    super.answerRate,
    super.correctRate,
    this.onTime = 0,
    this.late = 0,
    this.absent = 0,
    this.leave = 0,
    this.attendanceRate,
  });

  factory SummaryStat.fromJson(Map<String, dynamic> j) {
    final s = StudentStat.fromJson(j);
    return SummaryStat(
      userId: s.userId,
      displayName: s.displayName,
      studentNo: s.studentNo,
      seatNo: s.seatNo,
      totalItems: s.totalItems,
      answered: s.answered,
      correct: s.correct,
      answerRate: s.answerRate,
      correctRate: s.correctRate,
      onTime: _int(j['on_time']),
      late: _int(j['late']),
      absent: _int(j['absent']),
      leave: _int(j['leave']),
      attendanceRate: _rate(j['attendance_rate']),
    );
  }

  final int onTime;
  final int late;
  final int absent;
  final int leave;
  final double? attendanceRate;
}

/// `GET /courses/{cid}/stats/folders` row (T-GRD-02); [folderId] null = unfiled activities.
class FolderStat {
  const FolderStat({
    this.folderId,
    this.folderName,
    this.activities = 0,
    this.items = 0,
    this.responses = 0,
    this.answerRate,
    this.correctRate,
  });

  factory FolderStat.fromJson(Map<String, dynamic> j) => FolderStat(
    folderId: j['folder_id'] as String?,
    folderName: j['folder_name'] as String?,
    activities: _int(j['activities']),
    items: _int(j['items']),
    responses: _int(j['responses']),
    answerRate: _rate(j['answer_rate']),
    correctRate: _rate(j['correct_rate']),
  );

  final String? folderId;
  final String? folderName;
  final int activities;
  final int items;
  final int responses;
  final double? answerRate;
  final double? correctRate;
}

/// A stats read: either a page of rows or the large-course 202 "computing" answer (A-12, SDD §12.2 #6).
sealed class StatsFetch<T> {
  const StatsFetch();
}

class StatsComputing<T> extends StatsFetch<T> {
  const StatsComputing(this.retryAfter);

  /// Seconds before the next poll (`retry_after` / `Retry-After`).
  final int retryAfter;
}

class StatsReady<T> extends StatsFetch<T> {
  const StatsReady(this.items, {this.nextCursor, this.total});
  final List<T> items;
  final String? nextCursor;

  /// Route-level count: `closed_sessions` (summary) or `roster_count` (folders).
  final int? total;
}

/// `0.8333` → `83.3%`; null (no denominator) → `—`.
String formatRate(double? r) => r == null ? '—' : '${(r * 100).toStringAsFixed(1)}%';
