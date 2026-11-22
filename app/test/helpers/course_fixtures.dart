import 'fake_api.dart';

Map<String, dynamic> courseSummary(String id, String title, {String role = 'owner', String? semester = '114-1'}) => {
  'id': id,
  'title': title,
  'semester': semester,
  'role': role,
  'created_at': 1,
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
  'description': '每週二',
  'role': role,
  'visible_to_students': true,
  'student_history_enabled': true,
  'created_at': 1,
  if (role != 'student') ...{'rev': rev, 'join_code': enabled ? joinCode : null, 'join_code_enabled': enabled, 'updated_at': 1},
};

/// An empty `GET /me/home` (the signed-in landing page).
Map<String, dynamic> homeJson({
  int serverNow = 0,
  List<Object> live = const [],
  List<Object> today = const [],
  List<Object> todo = const [],
  List<Object> announcements = const [],
  int unread = 0,
}) => {'server_now': serverNow, 'live': live, 'today': today, 'todo': todo, 'announcements': announcements, 'unread_count': unread};

/// Routes every course page needs: the list (parent route), the detail (shell) and the home summary
/// (signed-in landing).
Routes courseRoutes({List<Map<String, dynamic>> list = const [], Map<String, dynamic>? detail}) => {
  'GET /me/home': (o) async => json(homeJson()),
  'GET /courses': (o) async => json({'results': list}),
  'GET /courses/c1': (o) async => json(detail ?? courseDetail()),
  'GET /courses/c1/folders': (o) async => json({'results': <Object>[]}),
};
