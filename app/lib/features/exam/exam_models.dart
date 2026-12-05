import '../../l10n/gen/app_localizations.dart';
import '../activities/activity_models.dart';

int _int(Object? v, [int f = 0]) => v is num ? v.toInt() : f;
int? _intOrNull(Object? v) => v is num ? v.toInt() : null;
double? _num(Object? v) => v is num ? v.toDouble() : null;
Map<String, dynamic> _map(Object? v) => v is Map ? Map<String, dynamic>.from(v) : const {};
List<Map<String, dynamic>> _list(Object? v) => [for (final e in (v is List ? v : const <Object>[])) _map(e)];

/// Most points an item (and a grade) may carry (POLICY.EXAM_POINTS_MAX).
const examPointsMax = 1000;

/// Most grades in one `grades:bulk` (POLICY.GRADES_BULK_MAX).
const gradesBulkMax = 500;

/// `12`, `7.5`, `3.25` — at most two decimals, no trailing zeros.
String formatScore(num? v) {
  if (v == null) return '–';
  final r = (v * 100).round() / 100;
  if (r == r.roundToDouble()) return r.round().toString();
  return r.toStringAsFixed(2).replaceFirst(RegExp(r'0$'), '');
}

final _scorePattern = RegExp(r'^\d+(\.\d{1,2})?$');

/// Parses a points / grade field: null when empty, else the value or a validation key
/// (the backend's `exam.validation.*`, so both sides show the same message).
({double? value, String? error}) parseScore(String text, {double? max}) {
  final t = text.trim();
  if (t.isEmpty) return (value: null, error: null);
  final v = double.tryParse(t);
  if (v == null || v.isNaN) return (value: null, error: 'exam.validation.scoreNumber');
  if (v < 0 || v > examPointsMax) return (value: null, error: 'exam.validation.scoreRange');
  if (!_scorePattern.hasMatch(t)) return (value: null, error: 'exam.validation.scorePrecision');
  if (max != null && v > max) return (value: null, error: 'exam.validation.scoreAbovePoints');
  return (value: v, error: null);
}

/// One row of `GET /activities/{aid}/responses` on an exam (T-EXAM-05): the answer plus its grade.
class GradeEntry {
  const GradeEntry({
    required this.responseId,
    required this.itemId,
    required this.answer,
    this.userId,
    this.displayName,
    this.isCorrect,
    this.submittedAt = 0,
    this.score,
    this.gradedBy,
    this.gradedAt,
    this.gradeRev = 0,
  });

  factory GradeEntry.fromJson(Map<String, dynamic> j) => GradeEntry(
    responseId: j['response_id'] as String? ?? '',
    itemId: j['item_id'] as String? ?? '',
    answer: Answer.fromJson(j['answer']),
    userId: j['user_id'] as String?,
    displayName: j['display_name'] as String?,
    isCorrect: j['is_correct'] as bool?,
    submittedAt: _int(j['submitted_at']),
    score: _num(j['score']),
    gradedBy: j['graded_by'] as String?,
    gradedAt: _intOrNull(j['graded_at']),
    gradeRev: _int(j['grade_rev']),
  );

  final String responseId;
  final String itemId;
  final Answer answer;
  final String? userId;
  final String? displayName;
  final bool? isCorrect;
  final int submittedAt;
  final double? score;
  final String? gradedBy;
  final int? gradedAt;

  /// Optimistic lock of grading (`PATCH /responses/{rid}/grade` `rev`).
  final int gradeRev;

  /// Has a score: graded by hand, or scored automatically (choice items, keyed text items T-EXAM-07).
  bool get graded => score != null;

  /// Graded by hand (T-EXAM-05); takes priority over a text key's automatic score.
  bool get manual => gradedAt != null;

  /// Scored automatically (no hand grade).
  bool get auto => score != null && gradedAt == null;

  GradeEntry withGrade({required double? score, required int gradeRev, String? gradedBy, int? gradedAt}) => GradeEntry(
    responseId: responseId,
    itemId: itemId,
    answer: answer,
    userId: userId,
    displayName: displayName,
    isCorrect: isCorrect,
    submittedAt: submittedAt,
    score: score,
    gradedBy: gradedBy,
    gradedAt: gradedAt,
    gradeRev: gradeRev,
  );
}

/// `PATCH /responses/{rid}/grade` result: the grade plus the recomputed paper.
class GradeResult {
  const GradeResult({
    required this.responseId,
    this.score,
    this.gradedBy,
    this.gradedAt,
    this.gradeRev = 0,
    this.submissionStatus,
    this.totalScore,
  });

  factory GradeResult.fromJson(Map<String, dynamic> j) {
    final sub = _map(j['submission']);
    return GradeResult(
      responseId: j['response_id'] as String? ?? '',
      score: _num(j['score']),
      gradedBy: j['graded_by'] as String?,
      gradedAt: _intOrNull(j['graded_at']),
      gradeRev: _int(j['grade_rev']),
      submissionStatus: sub['status'] as String?,
      totalScore: _num(sub['total_score']),
    );
  }

  final String responseId;
  final double? score;
  final String? gradedBy;
  final int? gradedAt;
  final int gradeRev;
  final String? submissionStatus;
  final double? totalScore;
}

/// `POST /activities/{aid}/grades:bulk` result: applied rows and rows whose `grade_rev` moved.
class BulkGradeResult {
  const BulkGradeResult({this.updated = 0, this.results = const [], this.conflicts = const {}});

  factory BulkGradeResult.fromJson(Map<String, dynamic> j) => BulkGradeResult(
    updated: _int(j['updated']),
    results: [for (final r in _list(j['results'])) GradeResult.fromJson(r)],
    conflicts: {for (final c in _list(j['conflicts'])) '${c['response_id']}': _int(c['current_rev'])},
  );

  final int updated;
  final List<GradeResult> results;

  /// response id → current grade_rev.
  final Map<String, int> conflicts;
}

/// Per-item line of `exam-stats` (T-EXAM-06).
class ExamItemStat {
  const ExamItemStat({
    required this.itemId,
    this.sort = 0,
    this.type = 'single',
    this.prompt = '',
    this.points,
    this.answeredCount = 0,
    this.correctCount,
    this.correctRate,
    this.gradedCount,
    this.ungradedCount,
    this.averageScore,
    this.scoreRate,
    this.keyed = false,
    this.manualCount,
  });

  factory ExamItemStat.fromJson(Map<String, dynamic> j) => ExamItemStat(
    itemId: j['item_id'] as String? ?? '',
    sort: _int(j['sort']),
    type: j['type'] as String? ?? 'single',
    prompt: j['prompt'] as String? ?? '',
    points: _num(j['points']),
    answeredCount: _int(j['answered_count']),
    correctCount: _intOrNull(j['correct_count']),
    correctRate: _num(j['correct_rate']),
    gradedCount: _intOrNull(j['graded_count']),
    ungradedCount: _intOrNull(j['ungraded_count']),
    averageScore: _num(j['average_score']),
    scoreRate: _num(j['score_rate']),
    keyed: j['keyed'] == true,
    manualCount: _intOrNull(j['manual_count']),
  );

  /// T-EXAM-07: a text item scored by its key (has a correct rate as well as grading progress).
  final bool keyed;

  /// Text / image items: answers graded by hand (the rest of [gradedCount] came from the key).
  final int? manualCount;

  final String itemId;
  final int sort;
  final String type;
  final String prompt;
  final double? points;
  final int answeredCount;

  /// Choice items.
  final int? correctCount;
  final double? correctRate;

  /// Manual items.
  final int? gradedCount;
  final int? ungradedCount;
  final double? averageScore;
  final double? scoreRate;

  bool get isManual => type == 'text' || type == 'image';
}

/// Per-student line of `exam-stats`.
class ExamStudentScore {
  const ExamStudentScore({
    required this.userId,
    required this.displayName,
    this.seatNo,
    this.studentNo,
    this.submissionId,
    this.status,
    this.startedAt,
    this.submittedAt,
    this.autoScore,
    this.manualScore,
    this.totalScore,
  });

  factory ExamStudentScore.fromJson(Map<String, dynamic> j) => ExamStudentScore(
    userId: j['user_id'] as String? ?? '',
    displayName: j['display_name'] as String? ?? '',
    seatNo: _intOrNull(j['seat_no']),
    studentNo: j['student_no'] as String?,
    submissionId: j['submission_id'] as String?,
    status: j['status'] as String?,
    startedAt: _intOrNull(j['started_at']),
    submittedAt: _intOrNull(j['submitted_at']),
    autoScore: _num(j['auto_score']),
    manualScore: _num(j['manual_score']),
    totalScore: _num(j['total_score']),
  );

  final String userId;
  final String displayName;
  final int? seatNo;
  final String? studentNo;
  final String? submissionId;

  /// null (never opened) / `in_progress` / `submitted` / `graded`.
  final String? status;
  final int? startedAt;
  final int? submittedAt;
  final double? autoScore;
  final double? manualScore;
  final double? totalScore;

  bool get handedIn => status == 'submitted' || status == 'graded';
}

/// `GET /activities/{aid}/exam-stats` (T-EXAM-06): settled data only.
class ExamStats {
  const ExamStats({
    required this.activityId,
    this.runNo = 1,
    this.totalPoints = 0,
    this.rosterCount = 0,
    this.submittedCount = 0,
    this.gradedCount = 0,
    this.inProgressCount = 0,
    this.notSubmittedCount = 0,
    this.average,
    this.median,
    this.max,
    this.min,
    this.stdev,
    this.distribution = const [],
    this.items = const [],
    this.students = const [],
  });

  factory ExamStats.fromJson(Map<String, dynamic> j) => ExamStats(
    activityId: j['activity_id'] as String? ?? '',
    runNo: _int(j['run_no'], 1),
    totalPoints: _num(j['total_points']) ?? 0,
    rosterCount: _int(j['roster_count']),
    submittedCount: _int(j['submitted_count']),
    gradedCount: _int(j['graded_count']),
    inProgressCount: _int(j['in_progress_count']),
    notSubmittedCount: _int(j['not_submitted_count']),
    average: _num(j['average']),
    median: _num(j['median']),
    max: _num(j['max']),
    min: _num(j['min']),
    stdev: _num(j['stdev']),
    distribution: [for (final d in _list(j['distribution'])) (from: _num(d['from']) ?? 0, to: _num(d['to']) ?? 0, count: _int(d['count']))],
    items: [for (final i in _list(j['items'])) ExamItemStat.fromJson(i)],
    students: [for (final s in _list(j['students'])) ExamStudentScore.fromJson(s)],
  );

  final String activityId;
  final int runNo;
  final double totalPoints;
  final int rosterCount;
  final int submittedCount;
  final int gradedCount;
  final int inProgressCount;
  final int notSubmittedCount;
  final double? average;
  final double? median;
  final double? max;
  final double? min;
  final double? stdev;
  final List<({double from, double to, int count})> distribution;
  final List<ExamItemStat> items;
  final List<ExamStudentScore> students;
}

String examMultiScoringLabel(AppLocalizations l, String rule) => rule == 'per_option' ? l.examMultiPerOption : l.examMultiAllOrNothing;

String examSubmissionStatusLabel(AppLocalizations l, String? status) => switch (status) {
  'in_progress' => l.examStatusInProgress,
  'submitted' => l.examStatusSubmitted,
  'graded' => l.examStatusGraded,
  _ => l.examStatusNotStarted,
};

/// `x / y 分`.
String examScoreOf(AppLocalizations l, num? score, num? points) => l.examScoreOf(formatScore(score), formatScore(points));
