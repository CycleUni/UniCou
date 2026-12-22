/// One row of `GET /notifications`: a course announcement, assignment, exam or account notice kept
/// for the signed-in user, newest first. [link] is an in-app path (for example
/// `/courses/{cid}/announcements/{aid}`); null when the notice has nowhere to open.
class AppNotification {
  const AppNotification({
    required this.id,
    required this.kind,
    required this.title,
    required this.createdAt,
    this.courseId,
    this.courseName,
    this.courseColor,
    this.refId,
    this.body = '',
    this.readAt,
    this.link,
  });

  factory AppNotification.fromJson(Map<String, dynamic> j) => AppNotification(
    id: j['id']?.toString() ?? '',
    kind: j['kind'] as String? ?? '',
    courseId: j['course_id']?.toString(),
    courseName: j['course_name'] as String?,
    courseColor: j['course_color'] as String?,
    refId: j['ref_id']?.toString(),
    title: j['title'] as String? ?? '',
    body: j['body'] as String? ?? '',
    createdAt: notificationTime(j['created_at']) ?? DateTime.fromMillisecondsSinceEpoch(0),
    readAt: notificationTime(j['read_at']),
    link: j['link'] as String?,
  );

  final String id;

  /// The server's kind (`announcement`, `assignment`, `exam`, …); shown only through [title] / [body].
  final String kind;
  final String? courseId;
  final String? courseName;

  /// The course's color as the server sends it (a hex value or a palette name); the row's spine
  /// falls back to a color derived from [courseId] when it cannot be read.
  final String? courseColor;
  final String? refId;
  final String title;
  final String body;
  final DateTime createdAt;

  /// Null while unread.
  final DateTime? readAt;
  final String? link;

  bool get isUnread => readAt == null;

  AppNotification asRead(DateTime at) => AppNotification(
    id: id,
    kind: kind,
    courseId: courseId,
    courseName: courseName,
    courseColor: courseColor,
    refId: refId,
    title: title,
    body: body,
    createdAt: createdAt,
    readAt: readAt ?? at,
    link: link,
  );

  /// The same row unread again: rolling back an optimistic mark-read whose request failed.
  AppNotification asUnread() => AppNotification(
    id: id,
    kind: kind,
    courseId: courseId,
    courseName: courseName,
    courseColor: courseColor,
    refId: refId,
    title: title,
    body: body,
    createdAt: createdAt,
    link: link,
  );
}

/// A timestamp as the notifications API sends it: epoch milliseconds (seconds are accepted too)
/// or an ISO 8601 string. Null when absent or unreadable.
DateTime? notificationTime(Object? v) {
  if (v is num) {
    final n = v.toInt();
    // Below 2001-09-09 in milliseconds, the value can only be seconds.
    return DateTime.fromMillisecondsSinceEpoch(n < 100000000000 ? n * 1000 : n);
  }
  if (v is String && v.isNotEmpty) {
    return DateTime.tryParse(v) ?? notificationTime(int.tryParse(v));
  }
  return null;
}

/// The read-state filter of the notification center, sent as `read=` to `GET /notifications`.
enum NotificationReadFilter {
  all('all'),
  unread('unread'),
  read('read');

  const NotificationReadFilter(this.wire);

  final String wire;
}

/// One cursor page of `GET /notifications` (`{items, next_cursor}`).
class NotificationPage {
  const NotificationPage(this.items, this.nextCursor);

  factory NotificationPage.fromJson(Map<String, dynamic>? j) => NotificationPage([
    for (final r in (j?['items'] as List<dynamic>? ?? const []))
      if (r is Map) AppNotification.fromJson(Map<String, dynamic>.from(r)),
  ], j?['next_cursor'] as String?);

  final List<AppNotification> items;
  final String? nextCursor;
}

/// The in-app path a notification opens, or null when [link] is not one the app should open:
/// same-app paths only, never another host or a path escaping it (the push deep-link rule).
String? notificationRoute(String? link) {
  final r = link?.trim();
  if (r == null || r.isEmpty || !r.startsWith('/')) return null;
  if (r.contains('//') || r.contains('..') || r.contains('\\')) return null;
  final uri = Uri.tryParse(r);
  if (uri == null || uri.hasScheme || uri.hasAuthority) return null;
  return r;
}
