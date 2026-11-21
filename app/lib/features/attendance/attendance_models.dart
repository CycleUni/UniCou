int _int(Object? v, [int f = 0]) => v is num ? v.toInt() : f;
int? _intOrNull(Object? v) => v is num ? v.toInt() : null;

/// `attendance_sessions` row as the API returns it (T-ATT-01～06).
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
    this.rev = 0,
    this.createdAt = 0,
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
    rev: _int(j['rev']),
    createdAt: _int(j['created_at']),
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
  final int rev;
  final int createdAt;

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

  bool get suspicious => gpsFlag == 'out_of_range' || gpsFlag == 'low_accuracy';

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
    distanceM: distanceM,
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
  );

  final String userId;
  final String displayName;
  final String? studentNo;
  final int? seatNo;
  final int onTime;
  final int late;
  final int absent;
  final int leave;
}

class AttendanceSummary {
  const AttendanceSummary({required this.closedSessions, required this.rows});
  final int closedSessions;
  final List<SummaryRow> rows;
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
