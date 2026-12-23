import '../live_socket.dart';
import 'codec.dart';

/// One announcement / discussion / direct-message change pushed over the course socket (server: `contentEvent`,
/// docs/05, "content events"). [item] (an announcement, a topic or a message, as the REST endpoints return it minus the viewer's own
/// fields) and [replies] are there when the server sent the content; without them (over the size cap) the event is a hint and
/// the page that shows the thing reads it. Events carry `seq: 0` and are never replayed: after a reconnect the open lists
/// are read again.
class ContentEvent {
  const ContentEvent({
    required this.type,
    required this.op,
    required this.courseId,
    required this.id,
    this.rev,
    this.updatedAt = 0,
    this.title,
    this.by,
    this.authorId,
    this.item,
    this.replies,
    this.replyId,
    this.studentId,
    this.student,
    this.open,
    this.rows,
  });

  /// Null for a type that is not a content event (every other message of the socket, and any type this App does not know).
  static ContentEvent? parse(LiveEnvelope e) {
    if (!contentTypes.contains(e.type)) return null;
    final d = e.data;
    final id = d['id'] as String?;
    final op = d['op'] as String? ?? '';
    if (e.type == 'message.open') {
      return ContentEvent(type: e.type, op: 'open', courseId: d['course_id'] as String? ?? '', id: '', open: d['open'] == true);
    }
    if (id == null || op.isEmpty) return null;
    return ContentEvent(
      type: e.type,
      op: op,
      courseId: d['course_id'] as String? ?? '',
      id: id,
      rev: liveIntOrNull(d['rev']),
      updatedAt: liveInt(d['updated_at']),
      title: d['title'] as String?,
      by: d['by'] as String?,
      authorId: d['author_id'] as String?,
      item: d['item'] is Map ? Map<String, dynamic>.from(d['item'] as Map) : null,
      replies: d['replies'] is List
          ? [
              for (final r in d['replies'] as List<dynamic>)
                if (r is Map) Map<String, dynamic>.from(r),
            ]
          : null,
      replyId: d['reply_id'] as String?,
      studentId: d['student_id'] as String?,
      student: d['student'] is Map ? Map<String, dynamic>.from(d['student'] as Map) : null,
      rows: d['rows'] is List
          ? [
              for (final r in d['rows'] as List<dynamic>)
                if (r is Map) Map<String, dynamic>.from(r),
            ]
          : null,
    );
  }

  static const contentTypes = {
    'announcement.changed',
    'discussion.changed',
    'message.changed',
    'message.open',
    'assignment.changed',
    'submission.changed',
    'grade.changed',
  };

  final String type;
  final String op;
  final String courseId;

  /// The announcement, the topic, or the message.
  final String id;
  final int? rev;
  final int updatedAt;
  final String? title;

  /// Display name of the author of an announcement or topic (already public to every member).
  final String? by;

  /// Who wrote it: a client skips its own (the write already reloaded) and a blocked author's.
  final String? authorId;
  final Map<String, dynamic>? item;
  final List<Map<String, dynamic>>? replies;
  final String? replyId;
  final String? studentId;
  final Map<String, dynamic>? student;
  final bool? open;

  /// `submission.changed`: one entry per student (user_id, submitted, submitted_at, version, or the grade); no file names.
  final List<Map<String, dynamic>>? rows;

  bool get hasContent => item != null || (replies?.isNotEmpty ?? false);
}

/// What folding a [ContentEvent] into a loaded list did: the new [items], a not-yet-shown newcomer to offer ([incoming]:
/// "new announcement", inserted when the user asks, so the list never moves under a finger), and [fetchId] when only a read can say what
/// the item is now (an event without content, or a skipped revision).
class ContentFold<T> {
  const ContentFold(this.items, {this.incoming, this.fetchId});
  final List<T> items;
  final T? incoming;
  final String? fetchId;

  bool get changed => incoming != null || fetchId != null;
}
