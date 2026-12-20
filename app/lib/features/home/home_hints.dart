import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_state.dart';

int? _int(Object? v) => v is num ? v.toInt() : null;

/// One `home.hint` of the Home socket (server: homeHints.ts): something new in one of my courses while I am not in it. [n] events
/// were folded into it. A hint only carries a small summary (never a body); the details are read when the course is opened.
class HomeHint {
  const HomeHint({
    required this.courseId,
    required this.kind,
    required this.op,
    required this.id,
    this.n = 1,
    this.courseTitle = '',
    this.title = '',
    this.by,
    this.authorId,
    this.studentId,
    this.publishedAt,
    this.dueAt,
  });

  /// `announcement`, `message`, `assignment` or `discussion`.
  final String kind;

  /// `create`, or `due` (an assignment got a new due date).
  final String op;
  final String courseId;
  final String courseTitle;
  final String id;
  final int n;
  final String title;
  final String? by;
  final String? authorId;
  final String? studentId;
  final int? publishedAt;
  final int? dueAt;

  /// The hints of a `home.hint` frame's data. What does not parse (or a kind this App does not know) is left out.
  static List<HomeHint> parseAll(Object? data) {
    final list = data is Map ? data['hints'] : null;
    if (list is! List) return const [];
    return [
      for (final h in list)
        if (h is Map && h['course_id'] is String && h['id'] is String && h['kind'] is String && kinds.contains(h['kind']))
          HomeHint(
            courseId: h['course_id'] as String,
            kind: h['kind'] as String,
            op: h['op'] as String? ?? 'create',
            id: h['id'] as String,
            n: (_int(h['n']) ?? 1).clamp(1, 1000000),
            courseTitle: h['course_title'] as String? ?? '',
            title: h['title'] as String? ?? '',
            by: h['by'] as String?,
            authorId: h['author_id'] as String?,
            studentId: h['student_id'] as String?,
            publishedAt: _int(h['published_at']),
            dueAt: _int(h['due_at']),
          ),
    ];
  }

  static const kinds = {'announcement', 'message', 'assignment', 'discussion'};
}

/// What is new in one course since I last looked: shown as a badge on the course list. Assignments are not counted here: the
/// ones to hand in are Home's own to-do rows, so they come from the summary and need no second count.
class CourseNew {
  const CourseNew({this.announcements = 0, this.messages = 0, this.discussions = 0});
  final int announcements;
  final int messages;
  final int discussions;

  int get total => announcements + messages + discussions;

  CourseNew copyWith({int? announcements, int? messages, int? discussions}) => CourseNew(
    announcements: announcements ?? this.announcements,
    messages: messages ?? this.messages,
    discussions: discussions ?? this.discussions,
  );

  @override
  bool operator ==(Object other) =>
      other is CourseNew && other.announcements == announcements && other.messages == messages && other.discussions == discussions;

  @override
  int get hashCode => Object.hash(announcements, messages, discussions);
}

/// Per-course "new" counts, fed by `home.hint` frames with no request and corrected from the server:
///  - announcements: `course_unread` of every `GET /me/home` (the one reconcile, on load and after a reconnect), then +n per
///    hint; the course's own read state (the announcements tab) writes it back;
///  - discussions: the course's `/badges` count once opened ([CourseContentSync]), then +n per hint;
///  - messages: no server count exists; +n per hint until the course is opened.
/// Kept for the signed-in user only: a different user starts empty.
final courseNewProvider = NotifierProvider<CourseNewNotifier, Map<String, CourseNew>>(CourseNewNotifier.new);

class CourseNewNotifier extends Notifier<Map<String, CourseNew>> {
  @override
  Map<String, CourseNew> build() {
    ref.watch(authStateProvider.select((a) => a is SignedIn ? a.userId : null));
    return const {};
  }

  void _put(String courseId, CourseNew Function(CourseNew) f) {
    final old = state[courseId] ?? const CourseNew();
    final next = f(old);
    if (next == old) return;
    final copy = {...state};
    if (next.total == 0) {
      copy.remove(courseId);
    } else {
      copy[courseId] = next;
    }
    state = copy;
  }

  /// A hint arrived (no read): one more of its kind.
  void hint(HomeHint h) {
    switch (h.kind) {
      case 'announcement':
        _put(h.courseId, (c) => c.copyWith(announcements: c.announcements + h.n));
      case 'message':
        _put(h.courseId, (c) => c.copyWith(messages: c.messages + h.n));
      case 'discussion':
        _put(h.courseId, (c) => c.copyWith(discussions: c.discussions + h.n));
    }
  }

  /// `GET /me/home` answered: the server's unread announcements per course replace what the hints counted (they are included
  /// in it, or older than it). Courses it does not list have none.
  void reconcile(Map<String, int> unread) {
    for (final id in {...state.keys, ...unread.keys}) {
      _put(id, (c) => c.copyWith(announcements: unread[id] ?? 0));
    }
  }

  void setAnnouncements(String courseId, int n) => _put(courseId, (c) => c.copyWith(announcements: n < 0 ? 0 : n));
  void setDiscussions(String courseId, int n) => _put(courseId, (c) => c.copyWith(discussions: n < 0 ? 0 : n));
  void clearMessages(String courseId) => _put(courseId, (c) => c.copyWith(messages: 0));
}
