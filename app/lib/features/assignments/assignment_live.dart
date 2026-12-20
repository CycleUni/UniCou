import '../../core/realtime/live_state.dart' show ContentEvent, ContentFold, liveInt, liveIntOrNull;
import 'assignment_models.dart';

/// Folds an `assignment.changed` event into the loaded assignments list (pure; unit-tested). The pushed row is the one the REST list
/// returns for this viewer, minus their own submission / reveal state / file retention, which stay as they are ([Assignment.withViewerOf]).
///  - create: never inserted here (the list does not move under a finger): offered as `incoming`, or `fetchId` when the event
///    carried no content. One already in the list (this device's own write, a duplicate) changes nothing.
///  - update / due: replaces the row in place when its `rev` is newer; an event not newer is ignored; no content asks for a read.
///    A row that is not loaded (a draft that was published while this list was open) is offered like a create.
///  - delete: removes the row.
ContentFold<Assignment> foldAssignments(List<Assignment> items, ContentEvent e) {
  if (e.type != 'assignment.changed') return ContentFold(items);
  final at = items.indexWhere((a) => a.id == e.id);
  final item = e.item;
  switch (e.op) {
    case 'delete':
      return at < 0 ? ContentFold(items) : ContentFold([...items]..removeAt(at));
    case 'create' || 'update' || 'due':
      if (at < 0) {
        return item == null ? ContentFold(items, fetchId: e.id) : ContentFold(items, incoming: Assignment.fromJson(item));
      }
      final cur = items[at];
      final rev = e.rev;
      final curRev = cur.rev;
      if (rev != null && curRev != null && rev <= curRev) return ContentFold(items);
      if (item == null) return ContentFold(items, fetchId: e.id);
      return ContentFold([...items]..[at] = Assignment.fromJson(item).withViewerOf(cur));
  }
  return ContentFold(items);
}

/// Folds a `submission.changed` event into the loaded submissions list of [assignmentId] (pure; unit-tested). Rows are matched by
/// `user_id` and changed in place (the roster order never changes): a hand-in sets submitted / time / version and marks the files
/// stale (the event has no file names); a grade sets score, feedback and graded time. A student who is not in the list is left to
/// the roster hint. Returns [rows] itself when nothing changed.
List<SubmissionRow> foldSubmissionRows(List<SubmissionRow> rows, ContentEvent e, {required String assignmentId}) {
  if (e.type != 'submission.changed' || e.id != assignmentId || e.rows == null) return rows;
  var out = rows;
  for (final r in e.rows!) {
    final uid = r['user_id'];
    final at = out.indexWhere((x) => x.userId == uid);
    if (at < 0) continue;
    final cur = out[at];
    final SubmissionRow next;
    if (e.op == 'submit') {
      final version = liveInt(r['version']);
      if (cur.version != null && version != 0 && version <= cur.version!) continue; // an older or repeated event
      next = cur.copyWith(submitted: true, submittedAt: liveInt(r['submitted_at']), version: version, filesStale: true);
    } else if (e.op == 'grade') {
      final gradedAt = liveIntOrNull(r['graded_at']);
      final score = r['score'];
      next = cur.copyWith(
        score: score is num ? score.toDouble() : null,
        feedback: r['feedback'] as String? ?? '',
        gradedAt: gradedAt,
        clearGrade: true,
      );
    } else {
      continue;
    }
    if (identical(out, rows)) out = [...rows];
    out[at] = next;
  }
  return out;
}
