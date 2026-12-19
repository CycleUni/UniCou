import '../../shared/paging/paged.dart';

int? _intOrNull(Object? v) => v is num ? v.toInt() : null;
Map<String, dynamic> _map(Object? v) => v is Map ? Map<String, dynamic>.from(v) : const <String, dynamic>{};

/// A discussion topic (T-FBK-04; SDD §22.24). The detail carries its [replies]; list rows leave them empty.
class DiscussionTopic {
  const DiscussionTopic({
    required this.id,
    required this.courseId,
    required this.title,
    this.body = '',
    this.authorName,
    this.repliesOpen = true,
    this.replyCount = 0,
    this.lastReplyAt,
    this.createdAt = 0,
    this.updatedAt = 0,
    this.edited = false,
    this.replies = const [],
  });

  factory DiscussionTopic.fromJson(Map<String, dynamic> j) => DiscussionTopic(
    id: j['id'] as String,
    courseId: j['course_id'] as String? ?? '',
    title: j['title'] as String? ?? '',
    body: j['body'] as String? ?? '',
    authorName: _map(j['author'])['display_name'] as String?,
    repliesOpen: j['replies_open'] != false,
    replyCount: _intOrNull(j['reply_count']) ?? 0,
    lastReplyAt: _intOrNull(j['last_reply_at']),
    createdAt: _intOrNull(j['created_at']) ?? 0,
    updatedAt: _intOrNull(j['updated_at']) ?? 0,
    edited: j['edited'] == true,
    replies: [for (final r in j['replies'] as List<dynamic>? ?? const []) DiscussionReply.fromJson(_map(r))],
  );

  final String id;
  final String courseId;
  final String title;
  final String body;
  final String? authorName;
  final bool repliesOpen;
  final int replyCount;

  /// Epoch ms.
  final int? lastReplyAt;
  final int createdAt;
  final int updatedAt;
  final bool edited;
  final List<DiscussionReply> replies;

  DiscussionTopic copyWith({int? replyCount, int? lastReplyAt, bool? repliesOpen, List<DiscussionReply>? replies}) => DiscussionTopic(
    id: id,
    courseId: courseId,
    title: title,
    body: body,
    authorName: authorName,
    repliesOpen: repliesOpen ?? this.repliesOpen,
    replyCount: replyCount ?? this.replyCount,
    lastReplyAt: lastReplyAt ?? this.lastReplyAt,
    createdAt: createdAt,
    updatedAt: updatedAt,
    edited: edited,
    replies: replies ?? this.replies,
  );

  static Page<DiscussionTopic> page(Map<String, dynamic> j) => Page.fromJson(j, DiscussionTopic.fromJson);
}

/// One reply under a topic. [studentNo] is only sent to staff.
class DiscussionReply {
  const DiscussionReply({
    required this.id,
    required this.body,
    this.createdAt = 0,
    this.authorId,
    this.authorName,
    this.authorIsStaff = false,
    this.studentNo,
    this.mine = false,
  });

  factory DiscussionReply.fromJson(Map<String, dynamic> j) {
    final a = _map(j['author']);
    return DiscussionReply(
      id: j['id'] as String,
      body: j['body'] as String? ?? '',
      createdAt: _intOrNull(j['created_at']) ?? 0,
      authorId: a['id'] as String?,
      authorName: a['display_name'] as String?,
      authorIsStaff: a['staff'] == true,
      studentNo: a['student_no'] as String?,
      mine: j['mine'] == true,
    );
  }

  final String id;
  final String body;
  final int createdAt;
  final String? authorId;
  final String? authorName;
  final bool authorIsStaff;
  final String? studentNo;
  final bool mine;

  DiscussionReply withMine(bool value) => DiscussionReply(
    id: id,
    body: body,
    createdAt: createdAt,
    authorId: authorId,
    authorName: authorName,
    authorIsStaff: authorIsStaff,
    studentNo: studentNo,
    mine: value,
  );
}

/// The student a message thread is with.
class ThreadStudent {
  const ThreadStudent({required this.id, this.displayName, this.studentNo, this.seatNo});

  factory ThreadStudent.fromJson(Map<String, dynamic> j) => ThreadStudent(
    id: j['id'] as String,
    displayName: j['display_name'] as String?,
    studentNo: j['student_no'] as String?,
    seatNo: _intOrNull(j['seat_no']),
  );

  final String id;
  final String? displayName;
  final String? studentNo;
  final int? seatNo;
}

/// One row of the staff's message list.
class ThreadSummary {
  const ThreadSummary({required this.student, required this.lastBody, this.lastAt = 0, this.count = 0, this.awaitingReply = false});

  factory ThreadSummary.fromJson(Map<String, dynamic> j) {
    final last = _map(j['last']);
    return ThreadSummary(
      student: ThreadStudent.fromJson(_map(j['student'])),
      lastBody: last['body'] as String? ?? '',
      lastAt: _intOrNull(last['created_at']) ?? 0,
      count: _intOrNull(j['count']) ?? 0,
      awaitingReply: j['awaiting_reply'] == true,
    );
  }

  final ThreadStudent student;
  final String lastBody;
  final int lastAt;
  final int count;

  /// The last message is the student's.
  final bool awaitingReply;
}

/// `GET /courses/{cid}/messages` (staff).
class ThreadList {
  const ThreadList({required this.open, required this.threads});

  factory ThreadList.fromJson(Map<String, dynamic> j) => ThreadList(
    open: j['open'] == true,
    threads: [for (final t in j['threads'] as List<dynamic>? ?? const []) ThreadSummary.fromJson(_map(t))],
  );

  /// Students may write.
  final bool open;
  final List<ThreadSummary> threads;
}

/// One message between a student and the course's staff.
class DirectMessage {
  const DirectMessage({
    required this.id,
    required this.body,
    this.createdAt = 0,
    this.fromStudent = false,
    this.senderName,
    this.mine = false,
  });

  factory DirectMessage.fromJson(Map<String, dynamic> j) => DirectMessage(
    id: j['id'] as String,
    body: j['body'] as String? ?? '',
    createdAt: _intOrNull(j['created_at']) ?? 0,
    fromStudent: j['from_student'] == true,
    senderName: _map(j['sender'])['display_name'] as String?,
    mine: j['mine'] == true,
  );

  final String id;
  final String body;
  final int createdAt;
  final bool fromStudent;
  final String? senderName;
  final bool mine;

  DirectMessage withMine(bool value) =>
      DirectMessage(id: id, body: body, createdAt: createdAt, fromStudent: fromStudent, senderName: senderName, mine: value);
}

/// `GET /courses/{cid}/messages/{uid}`: one student's thread, oldest first.
class MessageThread {
  const MessageThread({required this.open, required this.student, required this.messages});

  factory MessageThread.fromJson(Map<String, dynamic> j) => MessageThread(
    open: j['open'] == true,
    student: ThreadStudent.fromJson(_map(j['student'])),
    messages: [for (final m in j['messages'] as List<dynamic>? ?? const []) DirectMessage.fromJson(_map(m))],
  );

  final bool open;
  final ThreadStudent student;
  final List<DirectMessage> messages;
}
