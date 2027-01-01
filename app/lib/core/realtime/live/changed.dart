import '../live_socket.dart';
import '../live_state.dart';

/// What a `course.changed` hint can be about (docs/02-SDD.md 9.4.3). The server's list is COURSE_CHANGED_SCOPES in
/// api/src/durable-objects/live/protocol.ts; a test keeps the two equal. A scope this App does not know is ignored, so the
/// server may add one without breaking an older App. To add one: append it here and there, then
/// `notifyCourseChanged(env, courseId, {scope, audience})` after the write and `listenCourseChanged(ref, courseId, scope, reload)`
/// on the screen.
const courseChangedScopes = {
  'assignments',
  'submissions',
  'feedback_first',
  'roster',
  'groups',
  'grades',
  'exams',
  'exam_grading',
  'attendance',
  'activities',
  'exports',
  'settings',
  // Batch D.
  'slides',
  'alerts',
  'stats',
  // An exam's page limits lifted: for this student, or the cover for all.
  'exam_limits',
};

/// Folds `course.changed {course_id, scope, id?, rev?}` into [LiveState.changedRevision] (one counter per scope, bumped on each
/// hint) and [LiveState.changedId] (the row it named, or absent for "anything in this scope"). Anything else, and a scope not in
/// [courseChangedScopes], returns [s] itself.
LiveState reduceCourseChanged(LiveState s, LiveEnvelope e) {
  if (e.type != 'course.changed') return s;
  final scope = e.data['scope'];
  if (scope is! String || !courseChangedScopes.contains(scope)) return s;
  final id = e.data['id'];
  return s.copyWith(
    changedRevision: {...s.changedRevision, scope: (s.changedRevision[scope] ?? 0) + 1},
    changedId: {...s.changedId}..[scope] = id is String ? id : '',
    changedRev: {...s.changedRev}..[scope] = liveInt(e.data['rev']),
  );
}
