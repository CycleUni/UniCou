int _int(Object? v, [int f = 0]) => v is num ? v.toInt() : f;
int? _intOrNull(Object? v) => v is num ? v.toInt() : null;
double? _doubleOrNull(Object? v) => v is num ? v.toDouble() : null;

/// `review_reasons` of a record. An older server sends none: the location flag is then all there is to say. Unknown ones are kept.
List<String> _reviewReasons(Map<String, dynamic> j) => j['review_reasons'] is List
    ? [
        for (final r in j['review_reasons'] as List)
          if (r is String) r,
      ]
    : _reasonsAfter(j['gps_flag'] as String? ?? 'none', const []);

/// What is left to review once the location flag is [gpsFlag]: confirming answers everything, the other flags replace each other,
/// and the signs that have no flag ([before]) stay.
List<String> _reasonsAfter(String gpsFlag, List<String> before) => gpsFlag == 'confirmed'
    ? const []
    : [
        if (gpsFlag == 'out_of_range' || gpsFlag == 'low_accuracy') gpsFlag,
        for (final r in before)
          if (r != 'out_of_range' && r != 'low_accuracy') r,
      ];

/// How many records of a sheet have each status.
class StatusCounts {
  const StatusCounts({this.onTime = 0, this.late = 0, this.absent = 0, this.leave = 0});

  static StatusCounts? fromJson(Object? v) =>
      v is Map ? StatusCounts(onTime: _int(v['on_time']), late: _int(v['late']), absent: _int(v['absent']), leave: _int(v['leave'])) : null;

  final int onTime;
  final int late;
  final int absent;
  final int leave;

  /// Every status with its number, in the order they are always listed.
  List<(String status, int n)> get all => [('on_time', onTime), ('late', late), ('absent', absent), ('leave', leave)];
}

/// `attendance_sessions` row as the API returns it (T-ATT-01–06).
class AttendanceSheet {
  const AttendanceSheet({
    required this.id,
    required this.mode,
    required this.status,
    this.title = '',
    this.onTimeMin = 3,
    this.lateMin = 5,
    this.recordLate = true,
    this.codeRequired = false,
    this.radiusM,
    this.openedAt,
    this.onTimeUntil,
    this.closesAt,
    this.closedAt,
    this.recordCount,
    this.counts,
    this.rev = 0,
    this.createdAt = 0,
    this.scheduledOpenAt,
    this.scheduleId,
    this.showOnHome = true,
  });

  factory AttendanceSheet.fromJson(Map<String, dynamic> j) => AttendanceSheet(
    id: j['id'] as String,
    mode: j['mode'] as String? ?? 'quick',
    status: j['status'] as String? ?? 'scheduled',
    title: j['title'] as String? ?? '',
    onTimeMin: _int(j['on_time_min'], 3),
    lateMin: _int(j['late_min'], 5),
    recordLate: j['record_late'] != false,
    codeRequired: j['code_required'] == true,
    radiusM: _intOrNull(j['radius_m']),
    openedAt: _intOrNull(j['opened_at']),
    onTimeUntil: _intOrNull(j['on_time_until']),
    closesAt: _intOrNull(j['closes_at']),
    closedAt: _intOrNull(j['closed_at']),
    recordCount: _intOrNull(j['record_count']),
    counts: StatusCounts.fromJson(j['counts']),
    rev: _int(j['rev']),
    createdAt: _int(j['created_at']),
    scheduledOpenAt: _intOrNull(j['scheduled_open_at']),
    scheduleId: j['schedule_id'] as String?,
    showOnHome: j['show_on_home'] != false,
  );

  final String id;

  /// manual / quick / gps
  final String mode;

  /// scheduled / open / closing / flushing / flush_failed / closed / cancelled
  final String status;
  final String title;
  final int onTimeMin;
  final int lateMin;
  final bool recordLate;
  final bool codeRequired;
  final int? radiusM;
  final int? openedAt;
  final int? onTimeUntil;
  final int? closesAt;
  final int? closedAt;
  final int? recordCount;

  /// Of a closed sheet in the list; null for any other sheet and from an older server.
  final StatusCounts? counts;
  final int rev;
  final int createdAt;

  /// When a scheduled sheet (T-ATT-09) opens by itself; null for sheets started by hand.
  final int? scheduledOpenAt;
  final String? scheduleId;

  /// Listed on students' Home page while open (SDD §22.10); off = only inside the course.
  final bool showOnHome;

  bool get isLive => const {'open', 'closing', 'flushing', 'flush_failed'}.contains(status);
}

/// One student's record on a sheet.
class AttendanceRecord {
  const AttendanceRecord({
    required this.userId,
    required this.displayName,
    required this.status,
    required this.rev,
    this.studentNo,
    this.seatNo,
    this.leaveType,
    this.checkedInAt,
    this.gpsFlag = 'none',
    this.distanceM,
    this.reviewReasons = const [],
    this.source,
    this.inClass = true,
  });

  factory AttendanceRecord.fromJson(Map<String, dynamic> j) {
    final gps = j['gps'] is Map ? Map<String, dynamic>.from(j['gps'] as Map) : null;
    return AttendanceRecord(
      userId: j['user_id'] as String,
      displayName: j['display_name'] as String? ?? '',
      studentNo: j['student_no'] as String?,
      seatNo: _intOrNull(j['seat_no']),
      status: j['status'] as String? ?? 'absent',
      leaveType: j['leave_type'] as String?,
      checkedInAt: _intOrNull(j['checked_in_at']),
      gpsFlag: j['gps_flag'] as String? ?? 'none',
      distanceM: gps == null ? null : (gps['distance_m'] as num?)?.round(),
      reviewReasons: _reviewReasons(j),
      source: j['source'] as String?,
      inClass: j['in_class'] as bool? ?? true,
      rev: _int(j['rev']),
    );
  }

  final String userId;
  final String displayName;
  final String? studentNo;
  final int? seatNo;

  /// on_time / late / absent / leave
  final String status;
  final String? leaveType;
  final int? checkedInAt;

  /// none / out_of_range / low_accuracy / confirmed
  final String gpsFlag;
  final int? distanceM;
  final int rev;

  /// Why staff should look at this record (shared_device / mock_location / out_of_range / low_accuracy); empty once confirmed.
  /// A sign to check, not proof.
  final List<String> reviewReasons;

  /// Who wrote it last: `system` (as the sheet began), the student or staff; null when not known.
  final String? source;

  /// False for a student who has left the course since; true from an older server, which does not say.
  final bool inClass;

  bool get suspicious => reviewReasons.isNotEmpty;

  /// Among the rest that can be marked together: still in the class, did not check in, and staff said nothing about it.
  bool get untouchedAbsence => inClass && source == 'system' && status == 'absent';

  /// [merge], unless this record is already past that version.
  AttendanceRecord mergeNewer(Map<String, dynamic> j) => (_intOrNull(j['rev']) ?? rev) < rev ? this : merge(j);

  /// Merge a PATCH response / live change (which carry fewer fields).
  AttendanceRecord merge(Map<String, dynamic> j) => AttendanceRecord(
    userId: userId,
    displayName: displayName,
    studentNo: studentNo,
    seatNo: seatNo,
    status: j['status'] as String? ?? status,
    leaveType: j.containsKey('leave_type') ? j['leave_type'] as String? : leaveType,
    checkedInAt: j.containsKey('checked_in_at') ? _intOrNull(j['checked_in_at']) : checkedInAt,
    gpsFlag: j['gps_flag'] as String? ?? gpsFlag,
    reviewReasons: j['review_reasons'] is List ? _reviewReasons(j) : _reasonsAfter(j['gps_flag'] as String? ?? gpsFlag, reviewReasons),
    distanceM: distanceM,
    // A change that does not say who made it was made by somebody.
    source: j['source'] as String?,
    inClass: inClass,
    rev: j.containsKey('rev') ? _int(j['rev']) : rev,
  );
}

/// `GET /attendance/{id}/records` page plus where it came from.
class RecordsPage {
  const RecordsPage({required this.items, required this.nextCursor, required this.phase, this.counts});
  final List<AttendanceRecord> items;
  final String? nextCursor;
  final String phase;
  final Map<String, int>? counts;
}

class SummaryRow {
  const SummaryRow({
    required this.userId,
    required this.displayName,
    this.studentNo,
    this.seatNo,
    this.onTime = 0,
    this.late = 0,
    this.absent = 0,
    this.leave = 0,
    this.attendanceRate,
  });

  factory SummaryRow.fromJson(Map<String, dynamic> j) => SummaryRow(
    userId: j['user_id'] as String,
    displayName: j['display_name'] as String? ?? '',
    studentNo: j['student_no'] as String?,
    seatNo: _intOrNull(j['seat_no']),
    onTime: _int(j['on_time']),
    late: _int(j['late']),
    absent: _int(j['absent']),
    leave: _int(j['leave']),
    attendanceRate: _doubleOrNull(j['attendance_rate']),
  );

  final String userId;
  final String displayName;
  final String? studentNo;
  final int? seatNo;
  final int onTime;
  final int late;
  final int absent;
  final int leave;

  /// 0 to 1, out of the sheets the student was on the roster of; null when there is none.
  final double? attendanceRate;
}

class AttendanceSummary {
  const AttendanceSummary({required this.closedSessions, required this.rows});
  final int closedSessions;
  final List<SummaryRow> rows;
}

/// One column of the table: a closed sheet.
class MatrixSheet {
  const MatrixSheet({required this.id, required this.title, required this.mode, this.openedAt});

  factory MatrixSheet.fromJson(Map<String, dynamic> j) => MatrixSheet(
    id: j['id'] as String,
    title: j['title'] as String? ?? '',
    mode: j['mode'] as String? ?? 'quick',
    openedAt: _intOrNull(j['opened_at']),
  );

  final String id;
  final String title;
  final String mode;
  final int? openedAt;
}

/// One row of the table: a student, with a mark for each sheet.
class MatrixStudent {
  const MatrixStudent({required this.who, required this.marks});

  factory MatrixStudent.fromJson(Map<String, dynamic> j) =>
      MatrixStudent(who: SummaryRow.fromJson(j), marks: [for (final m in j['marks'] as List<dynamic>? ?? const []) m as String?]);

  /// The student and the totals.
  final SummaryRow who;

  /// on_time / late / absent / leave, in the order of the sheets; null = not on the roster of that sheet.
  final List<String?> marks;
}

/// `GET /courses/{cid}/attendance/matrix`: the whole class by every closed sheet, the oldest first.
class AttendanceMatrix {
  const AttendanceMatrix({required this.sheets, required this.students, this.inProgress = false});

  factory AttendanceMatrix.fromJson(Map<String, dynamic> j) => AttendanceMatrix(
    inProgress: j['in_progress'] == true,
    sheets: [for (final s in j['sheets'] as List<dynamic>? ?? const []) MatrixSheet.fromJson(Map<String, dynamic>.from(s as Map))],
    students: [for (final s in j['students'] as List<dynamic>? ?? const []) MatrixStudent.fromJson(Map<String, dynamic>.from(s as Map))],
  );

  /// Attendance, a question or an exam is running or being settled: not in the table yet.
  final bool inProgress;
  final List<MatrixSheet> sheets;
  final List<MatrixStudent> students;
}

/// `POST /attendance/{id}/check-in` result (S-ATT-01/02).
class CheckInResult {
  const CheckInResult({required this.status, this.checkedInAt, this.gpsFlag = 'none'});
  factory CheckInResult.fromJson(Map<String, dynamic> j) => CheckInResult(
    status: j['status'] as String? ?? 'absent',
    checkedInAt: _intOrNull(j['checked_in_at']),
    gpsFlag: j['gps_flag'] as String? ?? 'none',
  );

  final String status;
  final int? checkedInAt;
  final String gpsFlag;
}

/// `attendance_schedules` row (T-ATT-09): a weekly pattern expanded into `scheduled` sheets.
class AttendanceSchedule {
  const AttendanceSchedule({
    required this.id,
    required this.mode,
    required this.startDate,
    required this.endDate,
    required this.weekdays,
    required this.timeOfDay,
    this.timezone = 'Asia/Taipei',
    this.onTimeMin = 3,
    this.lateMin = 5,
    this.recordLate = true,
    this.radiusM,
    this.scheduled = 0,
    this.started = 0,
    this.cancelled = 0,
    this.nextOpenAt,
    this.createdAt = 0,
    this.createdSessions,
    this.showOnHome = true,
    this.autoOpen = false,
  });

  factory AttendanceSchedule.fromJson(Map<String, dynamic> j) {
    final sessions = j['sessions'] is Map ? Map<String, dynamic>.from(j['sessions'] as Map) : const <String, dynamic>{};
    final created = j['created_sessions'];
    return AttendanceSchedule(
      id: j['id'] as String,
      mode: j['mode'] as String? ?? 'quick',
      startDate: j['start_date'] as String? ?? '',
      endDate: j['end_date'] as String? ?? '',
      weekdays: [for (final d in j['weekdays'] as List<dynamic>? ?? const []) (d as num).toInt()],
      timeOfDay: j['time_of_day'] as String? ?? '',
      timezone: j['timezone'] as String? ?? 'Asia/Taipei',
      onTimeMin: _int(j['on_time_min'], 3),
      lateMin: _int(j['late_min'], 5),
      recordLate: j['record_late'] != false,
      radiusM: _intOrNull(j['radius_m']),
      scheduled: _int(sessions['scheduled']),
      started: _int(sessions['started']),
      cancelled: _int(sessions['cancelled']),
      nextOpenAt: _intOrNull(j['next_open_at']),
      createdAt: _int(j['created_at']),
      createdSessions: created is List ? created.length : null,
      showOnHome: j['show_on_home'] != false,
      autoOpen: j['auto_open'] == true,
    );
  }

  final String id;

  /// quick / gps
  final String mode;

  /// `YYYY-MM-DD`, inclusive.
  final String startDate;
  final String endDate;

  /// 0 = Sunday … 6 = Saturday.
  final List<int> weekdays;

  /// `HH:MM` in [timezone].
  final String timeOfDay;
  final String timezone;
  final int onTimeMin;
  final int lateMin;
  final bool recordLate;
  final int? radiusM;

  /// Inherited by every sheet the schedule creates (SDD §22.10).
  final bool showOnHome;

  /// Opt-in (SDD §22.17): only then does the backend open the sheets on time; otherwise the teacher opens them.
  final bool autoOpen;

  /// Sheet counts: not yet opened / opened (live or closed) / canceled.
  final int scheduled;
  final int started;
  final int cancelled;
  final int? nextOpenAt;
  final int createdAt;

  /// Only on the create response: how many sheets were made.
  final int? createdSessions;

  /// Optimistic auto-open flip; the server copy then replaces this row, a failure restores it.
  AttendanceSchedule copyWith({bool? autoOpen}) => AttendanceSchedule(
    id: id,
    mode: mode,
    startDate: startDate,
    endDate: endDate,
    weekdays: weekdays,
    timeOfDay: timeOfDay,
    timezone: timezone,
    onTimeMin: onTimeMin,
    lateMin: lateMin,
    recordLate: recordLate,
    radiusM: radiusM,
    scheduled: scheduled,
    started: started,
    cancelled: cancelled,
    nextOpenAt: nextOpenAt,
    createdAt: createdAt,
    createdSessions: createdSessions,
    showOnHome: showOnHome,
    autoOpen: autoOpen ?? this.autoOpen,
  );
}

/// One check-in with coordinates on the GPS map (T-ATT-08).
class LocationPin {
  const LocationPin({
    required this.userId,
    required this.displayName,
    required this.status,
    required this.lat,
    required this.lng,
    required this.rev,
    this.studentNo,
    this.seatNo,
    this.checkedInAt,
    this.accuracyM,
    this.distanceM,
    this.gpsFlag = 'none',
    this.reviewReasons = const [],
  });

  factory LocationPin.fromJson(Map<String, dynamic> j) => LocationPin(
    userId: j['user_id'] as String,
    displayName: j['display_name'] as String? ?? '',
    studentNo: j['student_no'] as String?,
    seatNo: _intOrNull(j['seat_no']),
    status: j['status'] as String? ?? 'absent',
    checkedInAt: _intOrNull(j['checked_in_at']),
    lat: (j['lat'] as num).toDouble(),
    lng: (j['lng'] as num).toDouble(),
    accuracyM: _doubleOrNull(j['accuracy_m']),
    distanceM: _doubleOrNull(j['distance_m']),
    gpsFlag: j['gps_flag'] as String? ?? 'none',
    reviewReasons: _reviewReasons(j),
    rev: _int(j['rev']),
  );

  final String userId;
  final String displayName;
  final String? studentNo;
  final int? seatNo;
  final String status;
  final int? checkedInAt;
  final double lat;
  final double lng;
  final double? accuracyM;
  final double? distanceM;

  /// none / out_of_range / low_accuracy / confirmed
  final String gpsFlag;
  final int rev;

  /// Why staff should look at this record (shared_device / mock_location / out_of_range / low_accuracy); empty once confirmed.
  /// A sign to check, not proof.
  final List<String> reviewReasons;

  bool get suspicious => reviewReasons.isNotEmpty;

  /// Merge a PATCH response.
  LocationPin merge(Map<String, dynamic> j) => LocationPin(
    userId: userId,
    displayName: displayName,
    studentNo: studentNo,
    seatNo: seatNo,
    status: j['status'] as String? ?? status,
    checkedInAt: j.containsKey('checked_in_at') ? _intOrNull(j['checked_in_at']) : checkedInAt,
    lat: lat,
    lng: lng,
    accuracyM: accuracyM,
    distanceM: distanceM,
    gpsFlag: j['gps_flag'] as String? ?? gpsFlag,
    reviewReasons: j['review_reasons'] is List ? _reviewReasons(j) : _reasonsAfter(j['gps_flag'] as String? ?? gpsFlag, reviewReasons),
    rev: j.containsKey('rev') ? _int(j['rev']) : rev,
  );
}

/// `GET /attendance/{id}/locations`.
class SheetLocations {
  const SheetLocations({
    required this.attendanceId,
    required this.mode,
    required this.phase,
    required this.pins,
    this.radiusM,
    this.centerLat,
    this.centerLng,
    this.purged = false,
  });

  factory SheetLocations.fromJson(Map<String, dynamic> j) {
    final c = j['center'] is Map ? Map<String, dynamic>.from(j['center'] as Map) : null;
    return SheetLocations(
      attendanceId: j['attendance_id'] as String? ?? '',
      mode: j['mode'] as String? ?? 'gps',
      phase: j['phase'] as String? ?? 'closed',
      radiusM: _intOrNull(j['radius_m']),
      centerLat: _doubleOrNull(c?['lat']),
      centerLng: _doubleOrNull(c?['lng']),
      purged: j['purged'] == true,
      pins: [for (final r in j['results'] as List<dynamic>? ?? const []) LocationPin.fromJson(Map<String, dynamic>.from(r as Map))],
    );
  }

  final String attendanceId;
  final String mode;
  final String phase;
  final int? radiusM;
  final double? centerLat;
  final double? centerLng;
  final bool purged;
  final List<LocationPin> pins;

  bool get hasCenter => centerLat != null && centerLng != null;
}

/// S-ATT-03 row: one settled sheet and the student's own record (null status: not on the roster then).
class MyAttendanceRow {
  const MyAttendanceRow({
    required this.attendanceId,
    required this.mode,
    this.title = '',
    this.openedAt,
    this.closedAt,
    this.status,
    this.leaveType,
    this.checkedInAt,
  });

  factory MyAttendanceRow.fromJson(Map<String, dynamic> j) => MyAttendanceRow(
    attendanceId: j['attendance_id'] as String,
    title: j['title'] as String? ?? '',
    mode: j['mode'] as String? ?? 'quick',
    openedAt: _intOrNull(j['opened_at']),
    closedAt: _intOrNull(j['closed_at']),
    status: j['status'] as String?,
    leaveType: j['leave_type'] as String?,
    checkedInAt: _intOrNull(j['checked_in_at']),
  );

  final String attendanceId;
  final String title;
  final String mode;
  final int? openedAt;
  final int? closedAt;
  final String? status;
  final String? leaveType;
  final int? checkedInAt;
}

/// `GET /courses/{cid}/me/attendance` (S-ATT-03).
class MyAttendance {
  const MyAttendance({
    required this.rows,
    this.closedSessions = 0,
    this.onTime = 0,
    this.late = 0,
    this.absent = 0,
    this.leave = 0,
    this.attendanceRate,
  });

  factory MyAttendance.fromJson(Map<String, dynamic> j) {
    final s = j['summary'] is Map ? Map<String, dynamic>.from(j['summary'] as Map) : const <String, dynamic>{};
    return MyAttendance(
      closedSessions: _int(s['closed_sessions']),
      onTime: _int(s['on_time']),
      late: _int(s['late']),
      absent: _int(s['absent']),
      leave: _int(s['leave']),
      attendanceRate: _doubleOrNull(s['attendance_rate']),
      rows: [for (final r in j['results'] as List<dynamic>? ?? const []) MyAttendanceRow.fromJson(Map<String, dynamic>.from(r as Map))],
    );
  }

  final int closedSessions;
  final int onTime;
  final int late;
  final int absent;
  final int leave;

  /// 0..1 (on time + late over closed sheets), null before any sheet closed.
  final double? attendanceRate;
  final List<MyAttendanceRow> rows;
}
