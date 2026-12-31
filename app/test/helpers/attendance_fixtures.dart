import 'dart:math' as math;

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

Map<String, dynamic> sheetJson({
  String id = 'a1',
  String mode = 'quick',
  String status = 'closed',
  int? records = 30,
  Map<String, int>? counts,
  bool showOnHome = true,
}) => {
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
  'counts': ?counts,
  'show_on_home': showOnHome,
  'rev': 0,
  'created_at': _now - 86400000,
};

/// [inClass]: null leaves `in_class` out, as an older server does. [reasons]: `review_reasons`; null leaves both review fields out, as an older server does.
Map<String, dynamic> recordJson(
  String uid, {
  String status = 'absent',
  String gps = 'none',
  int rev = 0,
  int seat = 1,
  double? distance,
  List<String>? reasons,
  String source = 'student',
  bool? inClass,
}) => {
  'user_id': uid,
  'display_name': '學生$uid',
  'student_no': 'B$uid',
  'seat_no': seat,
  'status': status,
  'leave_type': null,
  'checked_in_at': status == 'absent' ? null : _now,
  'source': source,
  'gps': distance == null ? null : {'lat': 25.0, 'lng': 121.5, 'accuracy_m': 10, 'distance_m': distance},
  'gps_flag': gps,
  if (reasons != null) ...{'needs_review': reasons.isNotEmpty, 'review_reasons': reasons},
  'in_class': ?inClass,
  'rev': rev,
};

/// As the server rounds it; null when no sheet counts.
double? rateOf(int attended, int sheets) => sheets == 0 ? null : (attended / sheets * 10000).round() / 10000;

/// `GET /courses/c1/attendance/matrix`: [sheets] by id, and for each student the marks in their order.
Map<String, dynamic> matrixJson(List<Map<String, Object?>> sheets, Map<String, List<String?>> marks, {bool inProgress = false}) => {
  'in_progress': inProgress,
  'sheets': sheets,
  'students': [
    for (final (i, e) in marks.entries.indexed)
      {
        'user_id': e.key,
        'display_name': '學生${e.key}',
        'student_no': 'B${e.key}',
        'seat_no': i + 1,
        'marks': e.value,
        for (final s in const ['on_time', 'late', 'absent', 'leave']) s: e.value.where((m) => m == s).length,
        'attendance_rate': rateOf(e.value.nonNulls.where((m) => m == 'on_time' || m == 'late').length, e.value.nonNulls.length),
      },
  ],
};

Map<String, Object?> matrixSheet(String id, {String title = '', String mode = 'quick', int? openedAt}) => {
  'id': id,
  'title': title,
  'mode': mode,
  'opened_at': openedAt,
};

/// Course c1 (as [role]) + live ticket + an attendance history.
Routes attendanceRoutes({
  String role = 'owner',
  List<Map<String, dynamic>> history = const [],
  List<Map<String, dynamic>> records = const [],
}) => {
  ...courseRoutes(detail: courseDetail(role: role)),
  'GET /courses/c1/attendance': (o) async => json({'results': history, 'next_cursor': null}),
  'GET /attendance/a1': (o) async => json(sheetJson(status: 'open')),
  'GET /attendance/a1/records': (o) async =>
      json({'results': records, 'next_cursor': null, 'phase': 'open', 'counts': null, 'source': 'live'}),
};

/// `attendance_schedules` row (T-ATT-09).
Map<String, dynamic> scheduleJson({
  String id = 'sc1',
  String mode = 'quick',
  List<int> weekdays = const [2],
  int scheduled = 10,
  int started = 2,
  int cancelled = 0,
  int? nextOpenAt,
  bool autoOpen = true,
}) => {
  'id': id,
  'course_id': 'c1',
  'mode': mode,
  'start_date': '2026-09-01',
  'end_date': '2027-01-10',
  'weekdays': weekdays,
  'time_of_day': '08:10',
  'timezone': 'Asia/Taipei',
  'on_time_min': 3,
  'late_min': 5,
  'record_late': true,
  'radius_m': 100,
  'center': mode == 'gps' ? {'lat': 25.0, 'lng': 121.5, 'accuracy_m': 10} : null,
  'sessions': {'scheduled': scheduled, 'started': started, 'cancelled': cancelled},
  'next_open_at': nextOpenAt,
  'auto_open': autoOpen,
  'created_at': _now,
};

/// One `GET /attendance/{id}/locations` row; [north]/[east] are metres from the centre (25.0, 121.5).
Map<String, dynamic> pinJson(
  String uid, {
  double north = 0,
  double east = 0,
  String gps = 'none',
  String status = 'on_time',
  int rev = 1,
  double? distance,
  int seat = 1,
  List<String>? reasons,
}) => {
  'user_id': uid,
  'display_name': '學生$uid',
  'student_no': 'B$uid',
  'seat_no': seat,
  'status': status,
  'checked_in_at': _now,
  'lat': 25.0 + north / 110574,
  'lng': 121.5 + east / (111320 * 0.9063077870366499),
  'accuracy_m': 10,
  'distance_m': distance ?? math.sqrt(north * north + east * east),
  'gps_flag': gps,
  if (reasons != null) ...{'needs_review': reasons.isNotEmpty, 'review_reasons': reasons},
  'rev': rev,
};

Map<String, dynamic> locationsJson(List<Map<String, dynamic>> pins, {bool purged = false, int radius = 100}) => {
  'attendance_id': 'a1',
  'mode': 'gps',
  'phase': 'closed',
  'radius_m': radius,
  'center': {'lat': 25.0, 'lng': 121.5, 'accuracy_m': 10},
  'purged': purged,
  'results': pins,
};
