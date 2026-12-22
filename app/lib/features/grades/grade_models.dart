/// Weighted course grade (regular grade, T-GRD-08, SDD §22.19). Component fractions are 0..1; totals 0..100.
library;

/// Components in display / export order (the API's GRADE_COMPONENTS).
const gradeComponents = ['attendance', 'answer_rate', 'correct_rate', 'exam', 'homework', 'peer'];

double? _num(Object? v) => v is num ? v.toDouble() : null;
int? _intOrNull(Object? v) => v is num ? v.toInt() : null;

/// `GET|PUT /courses/{cid}/grade-scheme`. [leaveCredit] null: excused sheets leave the denominator.
class GradeScheme {
  const GradeScheme({required this.weights, this.lateCredit = 100, this.leaveCredit = 0, this.visibleToStudents = false, this.rev = 0});

  factory GradeScheme.fromJson(Map<String, dynamic> j) {
    final w = Map<String, dynamic>.from(j['weights'] as Map? ?? const {});
    final a = Map<String, dynamic>.from(j['attendance'] as Map? ?? const {});
    return GradeScheme(
      weights: {for (final k in gradeComponents) k: (w[k] as num?)?.toInt() ?? 0},
      lateCredit: (a['late_credit'] as num?)?.toInt() ?? 100,
      leaveCredit: _intOrNull(a['leave_credit']),
      visibleToStudents: j['visible_to_students'] == true,
      rev: (j['rev'] as num?)?.toInt() ?? 0,
    );
  }

  final Map<String, int> weights;
  final int lateCredit;
  final int? leaveCredit;
  final bool visibleToStudents;
  final int rev;

  int get weightTotal => weights.values.fold(0, (a, b) => a + b);

  Map<String, Object?> toJson() => {
    'rev': rev,
    'weights': {for (final k in gradeComponents) k: weights[k] ?? 0},
    'attendance': {'late_credit': lateCredit, 'leave_credit': leaveCredit},
    'visible_to_students': visibleToStudents,
  };
}

/// A weighted component; [available] false = the course has no data for it yet (left out, others rescaled).
class GradeComponentInfo {
  const GradeComponentInfo(this.key, this.weight, {this.available = true});

  factory GradeComponentInfo.fromJson(Map<String, dynamic> j) =>
      GradeComponentInfo(j['key'] as String, (j['weight'] as num?)?.toInt() ?? 0, available: j['available'] != false);

  final String key;
  final int weight;
  final bool available;
}

List<GradeComponentInfo> componentsOf(Map<String, dynamic> d) => [
  for (final c in d['components'] as List<dynamic>? ?? const []) GradeComponentInfo.fromJson(Map<String, dynamic>.from(c as Map)),
];

Map<String, double?> scoresOf(Object? v) {
  final m = Map<String, dynamic>.from(v as Map? ?? const {});
  return {for (final k in gradeComponents) k: _num(m[k])};
}

/// A per-assignment column of the staff table (T-HW-03, SDD §22.26), in due order.
class GradeHwColumn {
  const GradeHwColumn({required this.id, required this.title, this.maxScore, this.scoresReleased = false});

  factory GradeHwColumn.fromJson(Map<String, dynamic> j) => GradeHwColumn(
    id: j['id'] as String,
    title: j['title'] as String? ?? '',
    maxScore: _num(j['max_score']),
    scoresReleased: j['scores_released'] == true,
  );

  final String id;
  final String title;

  /// Null = submission only.
  final double? maxScore;
  final bool scoresReleased;
}

List<GradeHwColumn> hwColumnsOf(Map<String, dynamic> d) => [
  for (final a in d['assignments'] as List<dynamic>? ?? const []) GradeHwColumn.fromJson(Map<String, dynamic>.from(a as Map)),
];

/// One student's cell of a [GradeHwColumn].
typedef GradeHwCell = ({bool submitted, double? score});

/// `GET /courses/{cid}/grades` row.
class GradeRow {
  const GradeRow({
    required this.userId,
    required this.displayName,
    this.studentNo,
    this.seatNo,
    this.scores = const {},
    this.homework = const {},
    this.total,
  });

  factory GradeRow.fromJson(Map<String, dynamic> j) => GradeRow(
    userId: j['user_id'] as String,
    displayName: j['display_name'] as String? ?? '',
    studentNo: j['student_no'] as String?,
    seatNo: _intOrNull(j['seat_no']),
    scores: scoresOf(j['scores']),
    homework: {
      for (final e in Map<String, dynamic>.from(j['homework'] as Map? ?? const {}).entries)
        e.key: (submitted: (e.value as Map?)?['submitted'] == true, score: _num((e.value as Map?)?['score'])),
    },
    total: _num(j['total']),
  );

  final String userId;
  final String displayName;
  final String? studentNo;
  final int? seatNo;
  final Map<String, double?> scores;

  /// Per assignment id.
  final Map<String, GradeHwCell> homework;
  final double? total;

  String get label => [?studentNo, displayName].join(' ');
}

/// `GET /courses/{cid}/me/grade`.
class MyGrade {
  const MyGrade({this.components = const [], this.scores = const {}, this.total, this.auditing = false});

  factory MyGrade.fromJson(Map<String, dynamic> j) => MyGrade(
    components: componentsOf(j),
    scores: scoresOf(j['scores']),
    total: _num(j['total']),
    auditing: j['auditing'] as bool? ?? false,
  );

  /// Auditing: no course grade.
  final bool auditing;

  final List<GradeComponentInfo> components;
  final Map<String, double?> scores;
  final double? total;
}

/// `87.35` → `87.4`; null → `—`.
String formatScore(double? s) => s == null ? '—' : s.toStringAsFixed(1);
