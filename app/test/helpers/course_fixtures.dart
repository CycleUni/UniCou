import 'fake_api.dart';

Map<String, dynamic> courseSummary(String id, String title, {String role = 'owner', String? semester = '114-1', String? ownerName}) => {
  'id': id,
  'title': title,
  'semester': semester,
  'role': role,
  'created_at': 1,
  'owner_name': ?ownerName,
};

Map<String, dynamic> courseDetail({
  String id = 'c1',
  String title = '微積分',
  String role = 'owner',
  int rev = 3,
  String? joinCode = 'ABC123',
  bool enabled = true,
}) => {
  'id': id,
  'title': title,
  'semester': '114-1',
  'region': 'tw',
  'description': '每週二',
  'role': role,
  'visible_to_students': true,
  'student_history_enabled': true,
  'created_at': 1,
  if (role != 'student') ...{'rev': rev, 'join_code': enabled ? joinCode : null, 'join_code_enabled': enabled, 'updated_at': 1},
};

/// `GET /courses/terms` as of 2026-12-15 (SDD §22.62): Taiwan's, the United States' and Japan's calendars;
/// [region] is the one a new course starts in.
Map<String, dynamic> termChoicesJson({String region = 'tw'}) {
  Map<String, Object> term(String code) => {'code': code, 'starts_at': 0, 'ends_at': 1};
  Map<String, Object> r(String id, String current, String next) => {'id': id, 'current': term(current), 'next': term(next)};
  return {
    'region': region,
    'regions': [r('tw', '115-1', '115-2'), r('us', 'Fall 2026', 'Spring 2027'), r('jp', '2026-2', '2027-1')],
  };
}

/// An empty `GET /me/home` (the signed-in landing page).
Map<String, dynamic> homeJson({
  int serverNow = 0,
  List<Object> live = const [],
  List<Object> today = const [],
  List<Object> todo = const [],
  List<Object> announcements = const [],
  int unread = 0,
  Map<String, int> courseUnread = const {},
  int friendRequests = 0,
}) => {
  'server_now': serverNow,
  'live': live,
  'today': today,
  'todo': todo,
  'announcements': announcements,
  'unread_count': unread,
  'course_unread': courseUnread,
  'friend_requests': friendRequests,
};

/// Routes every course page needs: the list (parent route), the detail (shell), the home summary
/// (signed-in landing) and the live ticket. The shell opens the live socket on every tab; without a
/// ticket route the fake 404 stops it as forbidden and the shell replaces the whole page. A test that
/// wants that stop overrides the ticket route after spreading this (for example answering 403).
Routes courseRoutes({List<Map<String, dynamic>> list = const [], Map<String, dynamic>? detail}) => {
  'GET /me/home': (o) async => json(homeJson()),
  'GET /courses': (o) async => json({'results': list}),
  'GET /courses/terms': (o) async => json(termChoicesJson()),
  'GET /courses/c1': (o) async => json(detail ?? courseDetail()),
  'GET /courses/c1/folders': (o) async => json({'results': <Object>[]}),
  ...liveTicketRoutes(),
};

/// The backend's built-in class-period table (SDD §22.10) as JSON rows.
const builtinPeriodRows = [
  ['1', '08:10', '09:00'],
  ['2', '09:10', '10:00'],
  ['3', '10:20', '11:10'],
  ['4', '11:20', '12:10'],
  ['5', '12:20', '13:10'],
  ['6', '13:20', '14:10'],
  ['7', '14:20', '15:10'],
  ['8', '15:30', '16:20'],
  ['9', '16:30', '17:20'],
  ['10', '17:30', '18:20'],
  ['11', '18:25', '19:15'],
  ['12', '19:20', '20:10'],
  ['13', '20:15', '21:05'],
  ['14', '21:10', '22:00'],
];

/// `{periods, source}` from `[label, start, end]` rows (the built-in table by default).
Map<String, dynamic> periodTable({List<List<String>> rows = builtinPeriodRows, String source = 'default'}) => {
  'periods': [
    for (final r in rows) {'label': r[0], 'start_time': r[1], 'end_time': r[2]},
  ],
  'source': source,
};

/// A meeting over periods [from]…[to] with times and labels derived from [rows], as the server sends it.
Map<String, dynamic> meetingJson(
  String id,
  int weekday,
  int from,
  int to, {
  String? location,
  List<List<String>> rows = builtinPeriodRows,
}) => {
  'id': id,
  'weekday': weekday,
  'period_from': from,
  'period_to': to,
  'start_time': rows[from][1],
  'end_time': rows[to][2],
  'from_label': rows[from][0],
  'to_label': rows[to][0],
  'location': location,
};
