/// SDD §22.58: retroactive corrections of a closed exam, as the API returns them.
library;

double? _num(Object? v) => (v as num?)?.toDouble();

List<Map<String, dynamic>> _maps(Object? v) => [for (final x in v as List<dynamic>? ?? const []) Map<String, dynamic>.from(x as Map)];

/// A hand-graded answer the correction would score differently; it stays unless the teacher picks it.
typedef ManualGrade = ({String responseId, double? score, double? corrected, bool replace});

/// One student's score before and after (a preview row, or a line of the record).
class ScoreChange {
  const ScoreChange({
    required this.userId,
    required this.name,
    this.studentNo,
    this.itemBefore,
    this.itemAfter,
    this.totalBefore,
    this.totalAfter,
    this.manual,
    this.replacedManual,
  });

  factory ScoreChange.fromJson(Map<String, dynamic> j) {
    final m = j['manual'] as Map?;
    return ScoreChange(
      userId: j['user_id'] as String,
      name: j['display_name'] as String? ?? '',
      studentNo: j['student_no'] as String?,
      itemBefore: _num(j['item_before']),
      itemAfter: _num(j['item_after']),
      totalBefore: _num(j['total_before']),
      totalAfter: _num(j['total_after']),
      manual: m == null
          ? null
          : (
              responseId: m['response_id'] as String,
              score: _num(m['score']),
              corrected: _num(m['corrected']),
              replace: m['replace'] == true,
            ),
      replacedManual: _num(j['replaced_manual']),
    );
  }

  final String userId;
  final String name;
  final String? studentNo;
  final double? itemBefore;
  final double? itemAfter;
  final double? totalBefore;
  final double? totalAfter;
  final ManualGrade? manual;
  final double? replacedManual;

  bool get totalChanged => totalBefore != totalAfter;
  String get label => [name, ?studentNo].join(' ');
}

class CorrectionPreview {
  const CorrectionPreview({
    required this.digest,
    required this.noChange,
    required this.rosterFrozen,
    required this.revealed,
    required this.pendingWindows,
    required this.counts,
    required this.students,
  });

  factory CorrectionPreview.fromJson(Map<String, dynamic> j) => CorrectionPreview(
    digest: j['digest'] as String,
    noChange: j['no_change'] == true,
    rosterFrozen: j['roster_frozen'] == true,
    revealed: j['revealed'] == true,
    pendingWindows: (j['pending_windows'] as num?)?.toInt() ?? 0,
    counts: {for (final e in (j['counts'] as Map).entries) e.key as String: (e.value as num).toInt()},
    students: [for (final s in _maps(j['students'])) ScoreChange.fromJson(s)],
  );

  final String digest;
  final bool noChange;
  final bool rosterFrozen;
  final bool revealed;
  final int pendingWindows;
  final Map<String, int> counts;
  final List<ScoreChange> students;

  int count(String key) => counts[key] ?? 0;
}

/// One applied correction (staff).
class ScoreCorrection {
  const ScoreCorrection({
    required this.id,
    required this.itemNo,
    required this.op,
    required this.reason,
    required this.actorName,
    required this.createdAt,
    required this.rosterFrozen,
    required this.changes,
  });

  factory ScoreCorrection.fromJson(Map<String, dynamic> j) => ScoreCorrection(
    id: j['id'] as String,
    itemNo: (j['item_no'] as num).toInt(),
    op: j['op'] as String,
    reason: j['reason'] as String? ?? '',
    actorName: j['actor_name'] as String? ?? '',
    createdAt: (j['created_at'] as num).toInt(),
    rosterFrozen: j['roster_frozen'] == true,
    changes: [for (final c in _maps(j['changes'])) ScoreChange.fromJson(c)],
  );

  final String id;
  final int itemNo;
  final String op;
  final String reason;
  final String actorName;
  final int createdAt;
  final bool rosterFrozen;
  final List<ScoreChange> changes;
}

/// A change of the signed-in student's own score.
class MyCorrection {
  const MyCorrection({
    required this.id,
    required this.itemId,
    required this.itemNo,
    required this.reason,
    this.itemBefore,
    this.itemAfter,
    this.totalBefore,
    this.totalAfter,
  });

  factory MyCorrection.fromJson(Map<String, dynamic> j) => MyCorrection(
    id: j['id'] as String,
    itemId: j['item_id'] as String,
    itemNo: (j['item_no'] as num).toInt(),
    reason: j['reason'] as String? ?? '',
    itemBefore: _num(j['item_before']),
    itemAfter: _num(j['item_after']),
    totalBefore: _num(j['total_before']),
    totalAfter: _num(j['total_after']),
  );

  final String id;
  final String itemId;
  final int itemNo;
  final String reason;
  final double? itemBefore;
  final double? itemAfter;
  final double? totalBefore;
  final double? totalAfter;
}

/// SDD §22.58.5: one version of the published scores, as staff list it.
/// [changed] is null for the first version: nothing stood before it.
typedef ScoreVersion = ({int no, String reason, String? actorName, DateTime at, int? changed});

ScoreVersion scoreVersionFromJson(Map<String, dynamic> j) => (
  no: (j['version_no'] as num).toInt(),
  reason: j['reason'] as String,
  actorName: j['actor_name'] as String?,
  at: DateTime.fromMillisecondsSinceEpoch((j['created_at'] as num).toInt()),
  changed: (j['changed'] as num?)?.toInt(),
);

/// SDD §22.58.6: what a later version did to one question's score.
typedef QuestionChange = ({double? from, double? to, String? reason});

/// SDD §22.58.7: the student's latest appeal about one question.
typedef MyAppeal = ({String category, String text, String status, String? answer});

/// How one question of my published paper was scored (`full` | `person` | `key`, null = no score yet).
class MyQuestion {
  const MyQuestion({required this.itemId, this.by, this.changes = const [], this.canAppeal = false, this.appeal});

  factory MyQuestion.fromJson(Map<String, dynamic> j) {
    final a = j['appeal'] as Map?;
    return MyQuestion(
      itemId: j['item_id'] as String,
      by: j['by'] as String?,
      changes: [
        for (final c in j['changes'] as List<dynamic>? ?? const [])
          (from: _num((c as Map)['from']), to: _num(c['to']), reason: c['reason'] as String?),
      ],
      canAppeal: j['can_appeal'] == true,
      appeal: a == null
          ? null
          : (category: a['category'] as String, text: a['text'] as String, status: a['status'] as String, answer: a['answer'] as String?),
    );
  }

  final String itemId;
  final String? by;
  final List<QuestionChange> changes;
  final bool canAppeal;
  final MyAppeal? appeal;
}

/// My own side of a published exam: the corrections that touched my paper, and each question's record.
typedef MyScores = ({List<MyCorrection> corrections, Map<String, MyQuestion> questions});

/// SDD §22.58.7: one appeal, as the teaching staff list it.
class ExamAppeal {
  const ExamAppeal({
    required this.id,
    required this.itemId,
    required this.itemNo,
    required this.name,
    required this.category,
    required this.text,
    required this.status,
    this.studentNo,
    this.answer,
  });

  factory ExamAppeal.fromJson(Map<String, dynamic> j) => ExamAppeal(
    id: j['id'] as String,
    itemId: j['item_id'] as String,
    itemNo: (j['item_no'] as num).toInt(),
    name: j['display_name'] as String? ?? '',
    studentNo: j['student_no'] as String?,
    category: j['category'] as String,
    text: j['text'] as String,
    status: j['status'] as String,
    answer: j['answer'] as String?,
  );

  final String id;
  final String itemId;
  final int itemNo;
  final String name;
  final String? studentNo;
  final String category;
  final String text;

  /// `open` | `accepted` | `rejected`.
  final String status;
  final String? answer;
}

typedef ExamAppeals = ({bool enabled, List<ExamAppeal> results});
