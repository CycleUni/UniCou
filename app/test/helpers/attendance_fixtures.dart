import 'course_fixtures.dart';
import 'fake_api.dart';

final _now = DateTime.now().millisecondsSinceEpoch;

Map<String, dynamic> liveSheet({
  String id = 'a1',
  String mode = 'quick',
  bool code = false,
  String phase = 'open',
  Map<String, int>? counts,
  Map<String, Object?>? mine,
}) => {
  'attendance_id': id,
  'phase': phase,
  'title': '',
  'mode': mode,
  'opened_at': _now,
  'on_time_until': _now + 3 * 60000,
  'closes_at': _now + 8 * 60000,
  'code_required': code,
  'counts': ?counts,
  'mine': ?mine,
};

Map<String, dynamic> sheetJson({String id = 'a1', String mode = 'quick', String status = 'closed', int? records = 30}) => {
  'id': id,
  'course_id': 'c1',
  'title': '',
  'mode': mode,
  'status': status,
  'on_time_min': 3,
  'late_min': 5,
  'record_late': true,
  'code_required': false,
  'radius_m': null,
  'center': null,
  'opened_at': _now - 86400000,
  'on_time_until': null,
  'closes_at': null,
  'closed_at': null,
  'close_reason': null,
  'record_count': records,
  'rev': 0,
  'created_at': _now - 86400000,
};

Map<String, dynamic> recordJson(String uid, {String status = 'absent', String gps = 'none', int rev = 0, int seat = 1, double? distance}) =>
    {
      'user_id': uid,
      'display_name': '學生$uid',
      'student_no': 'B$uid',
      'seat_no': seat,
      'status': status,
      'leave_type': null,
      'checked_in_at': status == 'absent' ? null : _now,
      'source': 'student',
      'gps': distance == null ? null : {'lat': 25.0, 'lng': 121.5, 'accuracy_m': 10, 'distance_m': distance},
      'gps_flag': gps,
      'rev': rev,
    };

/// Course c1 (as [role]) + live ticket + an attendance history.
Routes attendanceRoutes({
  String role = 'owner',
  List<Map<String, dynamic>> history = const [],
  List<Map<String, dynamic>> records = const [],
}) => {
  ...courseRoutes(detail: courseDetail(role: role)),
  ...liveTicketRoutes(),
  'GET /courses/c1/attendance': (o) async => json({'results': history, 'next_cursor': null}),
  'GET /attendance/a1/records': (o) async =>
      json({'results': records, 'next_cursor': null, 'phase': 'open', 'counts': null, 'source': 'live'}),
};
