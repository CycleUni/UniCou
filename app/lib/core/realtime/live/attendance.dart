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

  /// Student only.
  final MyCheckIn? mine;

  bool get isOpen => phase == 'open';

  /// Stopped but not settled yet (`closing` / `flushing` / `flush_failed`), as activities define it.
  bool get isSettling => const {'closing', 'flushing', 'flush_failed'}.contains(phase);

  LiveAttendance copyWith({String? phase, Map<String, int>? counts, MyCheckIn? mine}) => LiveAttendance(
    id: id,
    phase: phase ?? this.phase,
    mode: mode,
    title: title,
    openedAt: openedAt,
    onTimeUntil: onTimeUntil,
    closesAt: closesAt,
    codeRequired: codeRequired,
    counts: counts ?? this.counts,
    mine: mine ?? this.mine,
  );
}

/// One changed record (`attendance.updated.changed`), so a console can patch one row.
class AttendanceChange {
  const AttendanceChange({
    required this.attendanceId,
    required this.userId,
    required this.status,
    required this.gpsFlag,
    required this.serial,
    this.rev,
    this.details = const {},
  });

  factory AttendanceChange.fromJson(String attendanceId, Map<String, dynamic> j, {required int serial}) => AttendanceChange(
    attendanceId: attendanceId,
    userId: j['user_id'] as String,
    status: j['status'] as String? ?? 'absent',
    gpsFlag: j['gps_flag'] as String? ?? 'none',
    serial: serial,
    rev: liveIntOrNull(j['rev']),
    details: {
      for (final k in const ['checked_in_at', 'leave_type'])
        if (j.containsKey(k)) k: j[k],
    },
  );

  final String attendanceId;
  final String userId;
  final String status;
  final String gpsFlag;

  /// Increments per change so listeners see repeats of the same value.
  final int serial;

  /// The record's version after the change; null from a server that does not send it.
  final int? rev;

  /// `checked_in_at` and `leave_type`, each only when the event carried it (null is a value: the time was cleared).
  final Map<String, dynamic> details;

  /// The change as fields of a record.
  Map<String, dynamic> get fields => {'status': status, 'gps_flag': gpsFlag, 'rev': ?rev, ...details};

  /// Whether this takes the place of [other], an earlier heard change of the same record: events may arrive out of order (a
  /// reconnect sends the latest records again).
  bool replaces(AttendanceChange? other) => other?.rev == null || rev == null || rev! >= other!.rev!;
}
