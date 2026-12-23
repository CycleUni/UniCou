import '../../core/realtime/live_state.dart' show ContentEvent, liveInt, liveIntOrNull;
import '../exam/exam_models.dart';

/// One response's grade as someone else saved it: from a `grade.changed` event row (docs/02-SDD.md 9.4.5) or from a fresh
/// `GET /activities/{aid}/responses` row. [totalScore] is the paper's new total (events only).
class GradeUpdate {
  const GradeUpdate({
    required this.responseId,
    required this.gradeRev,
    this.userId,
    this.score,
    this.gradedBy,
    this.gradedAt,
    this.totalScore,
  });

  factory GradeUpdate.fromEntry(GradeEntry e) => GradeUpdate(
    responseId: e.responseId,
    gradeRev: e.gradeRev,
    userId: e.userId,
    score: e.score,
    gradedBy: e.gradedBy,
    gradedAt: e.gradedAt,
  );

  /// The rows of a `grade.changed` event of this exam ([activityId]); anything else yields none.
  static List<GradeUpdate> fromEvent(ContentEvent e, {required String activityId}) {
    if (e.type != 'grade.changed' || e.id != activityId) return const [];
    return [
      for (final r in e.rows ?? const <Map<String, dynamic>>[])
        if (r['response_id'] is String)
          GradeUpdate(
            responseId: r['response_id'] as String,
            gradeRev: liveInt(r['grade_rev']),
            userId: r['user_id'] as String?,
            score: r['score'] is num ? (r['score'] as num).toDouble() : null,
            gradedBy: r['graded_by'] as String?,
            gradedAt: liveIntOrNull(r['graded_at']),
            totalScore: r['total_score'] is num ? (r['total_score'] as num).toDouble() : null,
          ),
    ];
  }

  final String responseId;
  final int gradeRev;
  final String? userId;
  final double? score;
  final String? gradedBy;
  final int? gradedAt;
  final double? totalScore;
}

/// What folding other graders' grades into the rows on screen did.
class GradeMerge {
  const GradeMerge(this.rows, {this.applied = const {}, this.held = const {}});

  /// The rows; the same list object when nothing changed.
  final List<GradeEntry> rows;

  /// Response ids whose grade was replaced in place.
  final Set<String> applied;

  /// Rows the grader is editing right now that someone else graded meanwhile: the row is left as it is (text AND `grade_rev`, so
  /// saving still meets the server's 409), and their grade is kept here for a notice.
  final Map<String, GradeUpdate> held;

  bool get changed => applied.isNotEmpty || held.isNotEmpty;
}

/// Folds [updates] into [rows] (pure; unit-tested). A grade is applied in place only when its `grade_rev` is newer than the row's
/// AND the grader is not editing that row ([isDirty]: the typed score differs from the saved one, drafts of cluster grading
/// included). An older or equal revision (an echo of this grader's own save) changes nothing. Rows never move and answers are
/// untouched; an update for a response not on screen is ignored.
GradeMerge mergeGrades(List<GradeEntry> rows, Iterable<GradeUpdate> updates, {required bool Function(GradeEntry row) isDirty}) {
  var out = rows;
  final applied = <String>{};
  final held = <String, GradeUpdate>{};
  for (final u in updates) {
    final at = out.indexWhere((r) => r.responseId == u.responseId);
    if (at < 0) continue;
    final cur = out[at];
    if (u.gradeRev <= cur.gradeRev) continue;
    if (isDirty(cur)) {
      final prev = held[u.responseId];
      if (prev == null || prev.gradeRev < u.gradeRev) held[u.responseId] = u;
      continue;
    }
    if (identical(out, rows)) out = [...rows];
    out[at] = cur.withGrade(score: u.score, gradeRev: u.gradeRev, gradedBy: u.gradedBy, gradedAt: u.gradedAt);
    applied.add(u.responseId);
  }
  return GradeMerge(out, applied: applied, held: held);
}
