import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_state.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/realtime/live_socket.dart' show LiveEnvelope;
import '../../core/realtime/live_state.dart' show ContentEvent;
import '../announcements/announcements_repository.dart';
import 'course_badges.dart';

/// Keeps the course's tab badges in step with what the course socket pushes (announcement / discussion content events), with no
/// read of the server: a new announcement by someone else is one more unread, a new topic or reply one more unseen post.
/// Watched by the course shell for as long as it is open. [visiblePath] is the tab on screen (set by the shell): a tab being
/// looked at shows the content itself, so it does not count it as news.
class CourseContentSync {
  CourseContentSync(this._ref, this.courseId) {
    _sub = _ref.read(liveProvider(courseId).notifier).events.listen(handle);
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
    }
  }

  void dispose() => unawaited(_sub.cancel());
}

final courseContentSyncProvider = Provider.autoDispose.family<CourseContentSync, String>((ref, courseId) {
  final sync = CourseContentSync(ref, courseId);
  ref.onDispose(sync.dispose);
  return sync;
});
