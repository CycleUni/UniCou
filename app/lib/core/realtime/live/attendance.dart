import 'codec.dart';

/// My own check-in on an open sheet (student view of the snapshot).
class MyCheckIn {
  const MyCheckIn({required this.status, this.checkedInAt, this.gpsFlag = 'none'});
  factory MyCheckIn.fromJson(Map<String, dynamic> j) => MyCheckIn(
    status: j['status'] as String? ?? 'absent',
    checkedInAt: liveIntOrNull(j['checked_in_at']),
    gpsFlag: j['gps_flag'] as String? ?? 'none',
  );

  final String status;
  final int? checkedInAt;
  final String gpsFlag;

  bool get checkedIn => status == 'on_time' || status == 'late' || status == 'leave';
}

/// An attendance sheet the DO owns (`open` … `flush_failed`, SDD §11.2).
class LiveAttendance {
  const LiveAttendance({
    required this.id,
    required this.phase,
    required this.mode,
    this.title = '',
    this.openedAt = 0,
    this.onTimeUntil = 0,
    this.closesAt = 0,
    this.codeRequired = false,
    this.counts,
    this.present,
    this.roster,
    this.mine,
  });

  factory LiveAttendance.fromJson(Map<String, dynamic> j, {String? phase}) => LiveAttendance(
    id: j['attendance_id'] as String,
    phase: phase ?? j['phase'] as String? ?? 'open',
    mode: j['mode'] as String? ?? 'quick',
    title: j['title'] as String? ?? '',
    openedAt: liveInt(j['opened_at']),
    onTimeUntil: liveInt(j['on_time_until']),
    closesAt: liveInt(j['closes_at']),
    codeRequired: j['code_required'] == true,
    counts: j['counts'] is Map ? liveCounts(j['counts']) : null,
    present: liveIntOrNull(j['present']),
    roster: liveIntOrNull(j['roster']),
    mine: j['mine'] is Map ? MyCheckIn.fromJson(liveMap(j['mine'])) : null,
  );

  final String id;
  final String phase;
  final String mode;
  final String title;
  final int openedAt;
  final int onTimeUntil;
  final int closesAt;
  final bool codeRequired;

  /// Staff only: on_time, late, leave, absent, out_of_range, roster.
  final Map<String, int>? counts;

  /// Student only: how many are in (or excused), and of how many; null until the server said so.
  final int? present;
  final int? roster;

  /// Student only.
  final MyCheckIn? mine;

  bool get isOpen => phase == 'open';

  /// Stopped but not settled yet (`closing` / `flushing` / `flush_failed`), as activities define it.
  bool get isSettling => const {'closing', 'flushing', 'flush_failed'}.contains(phase);

  LiveAttendance copyWith({String? phase, Map<String, int>? counts, int? present, int? roster, MyCheckIn? mine}) => LiveAttendance(
    id: id,
    phase: phase ?? this.phase,
    mode: mode,
    title: title,
    openedAt: openedAt,
    onTimeUntil: onTimeUntil,
    closesAt: closesAt,
    codeRequired: codeRequired,
    counts: counts ?? this.counts,
    present: present ?? this.present,
    roster: roster ?? this.roster,
    mine: mine ?? this.mine,
  );
}

/// Most recent single-record change (`attendance.updated.changed`), so a console can patch one row.
class AttendanceChange {
  const AttendanceChange({
    required this.attendanceId,
    required this.userId,
    required this.status,
    required this.gpsFlag,
    required this.serial,
  });
  final String attendanceId;
  final String userId;
  final String status;
  final String gpsFlag;

  /// Increments per change so listeners see repeats of the same value.
  final int serial;
}
