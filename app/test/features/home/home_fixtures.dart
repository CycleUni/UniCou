import '../../helpers/course_fixtures.dart';

/// Monday 2026-11-23 10:30 in Asia/Taipei.
final mondayMorning = DateTime.utc(2026, 11, 23, 2, 30);

/// A Taipei wall-clock time on Monday 2026-11-23 as an instant.
DateTime taipeiAt(int hour, int minute) => DateTime.utc(2026, 11, 23, hour - 8, minute);

Map<String, dynamic> live(
  String id, {
  String kind = 'activity',
  String? activityKind = 'question',
  String role = 'student',
  bool done = false,
  int? openedAt = 1,
  int? endsAt,
  String title = '第一題',
  String courseId = 'c1',
  String courseTitle = '微積分',
}) => {
  'course_id': courseId,
  'course_title': courseTitle,
  'kind': kind,
  'id': id,
  'title': title,
  'activity_kind': kind == 'attendance' ? null : activityKind,
  'phase': 'open',
  'opened_at': openedAt,
  'ends_at': endsAt,
  'role': role,
  'done': done,
};

Map<String, dynamic> today(
  String id,
  int from,
  int to,
  String start,
  String end, {
  String title = '微積分',
  String courseId = 'c1',
  String? location = 'R101',
}) => {
  'course_id': courseId,
  'course_title': title,
  'meeting_id': id,
  'period_from': from,
  'period_to': to,
  'from_label': '${from + 1}',
  'to_label': '${to + 1}',
  'start_time': start,
  'end_time': end,
  'location': location,
};

Map<String, dynamic> todo(
  String id, {
  String kind = 'submit',
  String title = '作業一',
  int? dueAt,
  String courseId = 'c1',
  String courseTitle = '微積分',
  int submitted = 0,
  int roster = 0,
}) => {
  'kind': kind,
  'course_id': courseId,
  'course_title': courseTitle,
  'assignment_id': id,
  'title': title,
  'due_at': dueAt,
  'submitted_count': submitted,
  'roster_count': roster,
};

Map<String, dynamic> ann(
  String id, {
  bool read = false,
  int publishedAt = 1700000000000,
  String courseId = 'c1',
  String courseTitle = '微積分',
}) => {'course_id': courseId, 'course_title': courseTitle, 'id': id, 'title': '公告 $id', 'published_at': publishedAt, 'is_read': read};

/// A busy Monday morning at [now]: two open items, four classes, three to-dos and three announcements.
Map<String, dynamic> busyHome(DateTime now) {
  final ms = now.millisecondsSinceEpoch;
  const min = 60000;
  return homeJson(
    serverNow: ms,
    live: [
      live('at1', kind: 'attendance', title: '第 12 週點名', openedAt: ms - 5 * min, endsAt: ms + 5 * min),
      live('q1', activityKind: 'exam', title: '期中小考', done: true, courseId: 'c2', courseTitle: '線性代數'),
    ],
    today: [
      today('m1', 0, 0, '08:10', '09:00', title: '英文', courseId: 'c3'),
      today('m2', 2, 3, '10:20', '12:10'),
      today('m3', 5, 6, '13:20', '15:10', title: '線性代數', courseId: 'c2', location: null),
      today('m4', 7, 8, '15:30', '17:20', title: '普通物理', courseId: 'c4', location: '理學院 204'),
    ],
    todo: [
      todo('h1', title: '作業三：極限', dueAt: ms + 5 * 60 * min),
      todo('h2', title: '讀書心得', dueAt: ms + 2 * 24 * 60 * min, courseId: 'c3', courseTitle: '英文'),
      todo('h3', kind: 'review', title: '期中報告', courseId: 'c2', courseTitle: '線性代數', submitted: 12, roster: 40),
    ],
    announcements: [
      ann('n1', publishedAt: ms - 5 * min),
      ann('n2', publishedAt: ms - 26 * 60 * min, courseId: 'c2', courseTitle: '線性代數'),
      ann('n3', read: true, publishedAt: ms - 4 * 24 * 60 * min, courseId: 'c4', courseTitle: '普通物理'),
    ],
    unread: 2,
  );
}
