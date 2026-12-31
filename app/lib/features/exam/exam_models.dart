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
    this.activeMs,
    this.changes,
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
    activeMs: _intOrNull(j['active_ms']),
    changes: _intOrNull(j['changes']),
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

  /// A monitored exam: about how long the student was at this question, and how often the answer changed (null: not
  /// recorded, or graded without names).
  final int? activeMs;
  final int? changes;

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
    activeMs: activeMs,
    changes: changes,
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
    this.drawGroup,
    this.drawnCount,
    this.assignedSubmittedCount,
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
    drawGroup: j['draw_group'] as String?,
    drawnCount: _intOrNull(j['drawn_count']),
    assignedSubmittedCount: _intOrNull(j['assigned_submitted_count']),
  );

  /// T-EXAM-13: the item's draw group (null = every student gets it), how many students drew it and how many of
  /// them handed in (the correct rate's denominator).
  final String? drawGroup;
  final int? drawnCount;
  final int? assignedSubmittedCount;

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
    this.assignedItemIds,
    this.makeupPending = false,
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
    assignedItemIds: j['assigned_item_ids'] is List ? [for (final i in j['assigned_item_ids'] as List<dynamic>) '$i'] : null,
    makeupPending: j['makeup_pending'] == true,
  );

  final String userId;
  final String displayName;
  final int? seatNo;
  final String? studentNo;
  final String? submissionId;

  /// T-EXAM-13: the items drawn for this student (null = every item).
  final List<String>? assignedItemIds;

  /// T-EXAM-14: still has a window to come (make-up pending).
  final bool makeupPending;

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
    this.itemsPerStudent,
    this.drawGroups = const [],
    this.pendingWindows = const PendingWindows(),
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
    itemsPerStudent: _intOrNull(j['items_per_student']),
    drawGroups: [for (final g in _list(j['draw_groups'])) DrawGroup.fromJson(g)],
    pendingWindows: PendingWindows.fromJson(_map(j['pending_windows'])),
  );

  /// T-EXAM-13: items each student answers and the draw groups.
  final int? itemsPerStudent;
  final List<DrawGroup> drawGroups;

  /// T-EXAM-14: students with a window still to come; no reveal until it is empty.
  final PendingWindows pendingWindows;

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

/// A length of time in whole minutes where it is one, else minutes and seconds.
String examLengthText(AppLocalizations l, int sec) => sec % 60 == 0
    ? l.examTeachMinutes(sec ~/ 60)
    : sec < 60
    ? l.examMonitorSeconds(sec)
    : l.examMonitorMinutes(sec ~/ 60, sec % 60);

/// Localized "x / y points".
String examScoreOf(AppLocalizations l, num? score, num? points) => l.examScoreOf(formatScore(score), formatScore(points));

/// Students whose extension or make-up is still to come (`pending_windows`, or the `details` of 409
/// `exam.errWindowsPending`), and when the last one ends (null = one is open-ended).
class PendingWindows {
  const PendingWindows({this.userIds = const [], this.latestEndAt});

  factory PendingWindows.fromJson(Map<String, dynamic> j) => PendingWindows(
    userIds: [for (final u in (j['user_ids'] is List ? j['user_ids'] as List<dynamic> : const <Object>[])) '$u'],
    latestEndAt: _intOrNull(j['latest_end_at']),
  );

  final List<String> userIds;
  final int? latestEndAt;

  bool get any => userIds.isNotEmpty;
}

/// Reasons of an individual window (T-EXAM-14).
const examWindowReasons = ['accommodation', 'leave', 'other'];

/// One row of `GET /activities/{aid}/windows` (T-EXAM-14, staff): the extension (minutes or a multiplier) and / or the
/// make-up period, why, and the student's state now.
class ExamWindow {
  const ExamWindow({
    required this.userId,
    this.runNo = 1,
    this.extraSec,
    this.multiplierPct,
    this.makeupStartsAt,
    this.makeupEndsAt,
    this.reason = 'accommodation',
    this.note,
    this.rev = 1,
    this.state = 'class',
    this.myEndsAt,
    this.pending = false,
    this.displayName = '',
    this.seatNo,
    this.studentNo,
    this.active = true,
    this.submissionStatus,
  });

  factory ExamWindow.fromJson(Map<String, dynamic> j) => ExamWindow(
    userId: j['user_id'] as String? ?? '',
    runNo: _int(j['run_no'], 1),
    extraSec: _intOrNull(j['extra_sec']),
    multiplierPct: _intOrNull(j['multiplier_pct']),
    makeupStartsAt: _intOrNull(j['makeup_starts_at']),
    makeupEndsAt: _intOrNull(j['makeup_ends_at']),
    reason: j['reason'] as String? ?? 'other',
    note: j['note'] as String?,
    rev: _int(j['rev'], 1),
    state: j['state'] as String? ?? 'class',
    myEndsAt: _intOrNull(j['my_ends_at']),
    pending: j['pending'] == true,
    displayName: j['display_name'] as String? ?? '',
    seatNo: _intOrNull(j['seat_no']),
    studentNo: j['student_no'] as String?,
    active: j['active'] != false,
    submissionStatus: j['submission_status'] as String?,
  );

  final String userId;
  final int runNo;
  final int? extraSec;
  final int? multiplierPct;
  final int? makeupStartsAt;
  final int? makeupEndsAt;

  /// `accommodation` / `leave` / `other`.
  final String reason;
  final String? note;
  final int rev;

  /// `class` / `extended` / `makeup` / `pending` / `ended` (now).
  final String state;
  final int? myEndsAt;

  /// Still to come (pending window): blocks the reveal.
  final bool pending;
  final String displayName;
  final int? seatNo;
  final String? studentNo;

  /// Still an active student of the course (otherwise the window no longer counts).
  final bool active;
  final String? submissionStatus;

  bool get hasExtension => extraSec != null || multiplierPct != null;
  bool get hasMakeup => makeupStartsAt != null && makeupEndsAt != null;

  /// Writing on extra time right now.
  bool get extendedNow => active && state == 'extended';
  bool get makeupNow => active && state == 'makeup';

  String get name => [if (seatNo != null) '$seatNo', displayName].join(' ');
}

/// `GET /activities/{aid}/windows`: the run's windows and where the exam stands (class period over, make-up open).
class ExamWindowsView {
  const ExamWindowsView({
    required this.activityId,
    this.runNo = 1,
    this.status = 'ready',
    this.generalEndedAt,
    this.makeupOpen = false,
    this.firstRevealedAt,
    this.pendingCount = 0,
    this.results = const [],
  });

  factory ExamWindowsView.fromJson(Map<String, dynamic> j) => ExamWindowsView(
    activityId: j['activity_id'] as String? ?? '',
    runNo: _int(j['run_no'], 1),
    status: j['status'] as String? ?? 'ready',
    generalEndedAt: _intOrNull(j['general_ended_at']),
    makeupOpen: j['makeup_open'] == true,
    firstRevealedAt: _intOrNull(j['first_revealed_at']),
    pendingCount: _int(j['pending_count']),
    results: [for (final r in _list(j['results'])) ExamWindow.fromJson(r)],
  );

  final String activityId;
  final int runNo;
  final String status;

  /// The class period ended; students with an extension go on (`status` still `open`).
  final int? generalEndedAt;

  /// A restricted make-up reopen is running.
  final bool makeupOpen;

  /// Revealed at least once this run: windows can only shrink or go.
  final int? firstRevealedAt;
  final int pendingCount;
  final List<ExamWindow> results;

  List<ExamWindow> get extendedNow => [
    for (final w in results)
      if (w.extendedNow) w,
  ];

  List<ExamWindow> get makeupNow => [
    for (final w in results)
      if (w.makeupNow) w,
  ];

  /// Make-ups still to begin.
  List<ExamWindow> get makeupPending => [
    for (final w in results)
      if (w.active && w.state == 'pending' && w.hasMakeup) w,
  ];

  /// Extra time a plain "stop" lets go on: extensions of a live exam still running, not handed in.
  List<ExamWindow> get extensionHolders => [
    for (final w in results)
      if (w.active && w.hasExtension && w.pending && (w.state == 'class' || w.state == 'extended') && !_handedIn(w.submissionStatus)) w,
  ];

  /// Optimistic window removal / restore; the next server read then confirms it.
  ExamWindowsView copyWith({List<ExamWindow>? results, int? pendingCount}) => ExamWindowsView(
    activityId: activityId,
    runNo: runNo,
    status: status,
    generalEndedAt: generalEndedAt,
    makeupOpen: makeupOpen,
    firstRevealedAt: firstRevealedAt,
    pendingCount: pendingCount ?? this.pendingCount,
    results: results ?? this.results,
  );

  ExamWindow? of(String userId) {
    for (final w in results) {
      if (w.userId == userId) return w;
    }
    return null;
  }
}

bool _handedIn(String? status) => status == 'submitted' || status == 'graded';
