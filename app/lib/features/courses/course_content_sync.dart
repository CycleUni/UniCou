import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_state.dart';
import '../../core/realtime/course_changed.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/realtime/live_socket.dart' show LiveEnvelope;
import '../../core/realtime/live_state.dart' show ContentEvent;
import '../announcements/announcements_repository.dart';
import '../home/home_hints.dart';
import 'course_badges.dart';

/// Keeps the course's tab badges in step with what the course socket pushes (announcement / discussion content events), with no
/// read of the server: a new announcement by someone else is one more unread, a new topic or reply one more unseen post.
/// Watched by the course shell for as long as it is open. [visiblePath] is the tab on screen (set by the shell): a tab being
/// looked at shows the content itself, so it does not count it as news.
class CourseContentSync {
  CourseContentSync(this._ref, this.courseId) {
    _sub = _ref.read(liveProvider(courseId).notifier).events.listen(handle);
    // The course is open: what Home's badges counted for it is seen (or about to be, from the counts this course reads). Done
    // after the build that creates this object (a provider may not be changed while one is building).
    scheduleMicrotask(() {
      if (_ref.mounted) _ref.read(courseNewProvider.notifier).clearMessages(courseId);
    });
    // The course's own read state is the truth for the list's badges: they follow it (announcements read, discussions seen).
    _ref.listen<int?>(announcementUnreadProvider(courseId), (_, n) {
      if (n != null) _ref.read(courseNewProvider.notifier).setAnnouncements(courseId, n);
    });
    _ref.listen<int?>(courseBadgesProvider(courseId).select((b) => b?.discussions), (_, n) {
      if (n != null) _ref.read(courseNewProvider.notifier).setDiscussions(courseId, n);
    });
  }

  final Ref _ref;
  final String courseId;
  late final StreamSubscription<LiveEnvelope> _sub;
  String visiblePath = '';

  String? get _me {
    final a = _ref.read(authStateProvider);
    return a is SignedIn ? a.userId : null;
  }

  void handle(LiveEnvelope envelope) {
    final e = ContentEvent.parse(envelope);
    if (e == null || (e.courseId.isNotEmpty && e.courseId != courseId) || e.authorId == _me) return;
    switch ((e.type, e.op)) {
      case ('announcement.changed', 'create'):
        _ref.read(announcementUnreadProvider(courseId).notifier).increment();
      case ('discussion.changed', 'topic_create' || 'reply_add') when visiblePath != 'discussions':
        _ref.read(courseBadgesProvider(courseId).notifier).discussionPosted();
      case ('assignment.changed', 'create'):
        _ref.read(courseBadgesProvider(courseId).notifier).assignmentPublished();
      case ('assignment.changed', 'delete' || 'due'):
        _settleAssignments();
      case ('assignment.changed', 'update') when e.item == null || e.item!['status'] == 'closed':
        _settleAssignments();
    }
  }

  /// An assignment left, moved or closed: what is still to hand in is only known to the server, so ONE read of the counts (spread over
  /// 0..2 s, merged when several come together). A student only: staff have no such count.
  void _settleAssignments() {
    if (_ref.read(courseBadgesProvider(courseId))?.assignments == null) return;
    spreadChanged('$courseId/badges', () {
      if (_ref.mounted) unawaited(_ref.read(courseBadgesProvider(courseId).notifier).refresh());
    });
  }

  void dispose() => unawaited(_sub.cancel());
}

final courseContentSyncProvider = Provider.autoDispose.family<CourseContentSync, String>((ref, courseId) {
  final sync = CourseContentSync(ref, courseId);
  ref.onDispose(sync.dispose);
  return sync;
});
