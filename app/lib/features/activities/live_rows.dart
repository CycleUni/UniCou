import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/realtime/live_controller.dart';
import '../../core/realtime/live_state.dart';
import '../../shared/paging/paged.dart';
import '../courses/courses_repository.dart' show courseProvider;
import 'activity_models.dart';

/// Keeps a student's [list] in step with the course's live connection (call from build): an activity that opens or
/// settles patches its row, and only what [patchLiveRow] can't work out, or a resync, reads the list again ([reload],
/// which spreads the read over the class).
void listenLiveRows(
  WidgetRef ref,
  String courseId,
  PagedController<Activity> list, {
  required bool Function(String kind) keeps,
  required void Function() reload,
}) {
  ref.listen(liveProvider(courseId).select((s) => s.lastActivityChange), (_, c) {
    if (c == null) return;
    final history = ref.read(courseProvider(courseId)).value?.studentHistoryEnabled;
    if (!patchLiveRow(list, c, courseId: courseId, history: history, keeps: keeps)) reload();
  });
  ref.listen(liveProvider(courseId).select((s) => s.resyncRevision), (_, _) => reload());
}

/// A student's list of activities (newest first, as `GET /courses/{cid}/activities` orders them), patched from one
/// opened or settled activity instead of read again: every student of a class hears it at the same moment.
/// [keeps] says which kinds the list shows; [history] is the course's `student_history_enabled` (null: not known yet).
/// Returns false when the row cannot be worked out here, and the caller reads the list again.
bool patchLiveRow(
  PagedController<Activity> list,
  ActivityChange c, {
  required String courseId,
  required bool? history,
  required bool Function(String kind) keeps,
}) {
  final kind = c.kind;
  if (kind != null && !keeps(kind)) return true;
  final at = list.items.indexWhere((a) => a.id == c.activityId);
  if (!c.opened) {
    // An exam stays listed for a student who still has a make-up window on it, which only the server knows.
    if (history == null || (!history && (kind == null || kind == 'exam'))) return false;
    if (!history) {
      if (at >= 0) list.removeWhere((a) => a.id == c.activityId);
      return true;
    }
    if (at < 0) return false;
    list.replaceWhere((a) => a.id == c.activityId, list.items[at].copyWith(status: 'closed'));
    return true;
  }
  if (at >= 0) {
    list.replaceWhere((a) => a.id == c.activityId, list.items[at].copyWith(status: 'open'));
    return true;
  }
  if (kind == null) return false;
  // Ids are time-ordered (UUIDv7) like the list's creation order: the row goes before the first older one.
  final before = list.items.indexWhere((a) => a.id.compareTo(c.activityId) < 0);
  // Older than every loaded row: a later page brings it.
  if (before < 0 && !list.done) return true;
  final row = Activity.fromJson({'id': c.activityId, 'course_id': courseId, 'kind': kind, 'title': c.title ?? '', 'status': 'open'});
  list.insert(before < 0 ? list.items.length : before, row);
  return true;
}
