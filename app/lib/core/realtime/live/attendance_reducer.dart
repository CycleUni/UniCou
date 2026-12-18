import '../live_socket.dart';
import '../live_state.dart';

/// Attendance sheets: snapshot, opened / updated / closed / settled. Opening and settling bump
/// [LiveState.settledRevision] so staff lists re-read.
LiveState reduceAttendance(LiveState s, LiveEnvelope e) {
  final d = e.data;
  Map<String, LiveAttendance> att([void Function(Map<String, LiveAttendance>)? f]) {
    final m = Map<String, LiveAttendance>.of(s.attendance);
    f?.call(m);
    return m;
  }

  final attId = d['attendance_id'] as String?;
  switch (e.type) {
    case 'snapshot':
      return s.copyWith(
        attendance: {
          for (final a in (d['attendance'] as List<dynamic>? ?? const []))
            if (a is Map) (a['attendance_id'] as String): LiveAttendance.fromJson(liveMap(a)),
        },
      );
    case 'attendance.opened' when attId != null:
      return s.copyWith(
        attendance: att((m) => m[attId] = LiveAttendance.fromJson(d, phase: 'open')),
        settledRevision: s.settledRevision + 1,
      );
    case 'attendance.updated' when attId != null:
      final cur = s.attendance[attId];
      final changed = liveMap(d['changed']);
      return s.copyWith(
        attendance: cur == null ? null : att((m) => m[attId] = cur.copyWith(counts: liveCounts(d['counts']))),
        lastChange: changed.isEmpty
            ? null
            : AttendanceChange(
                attendanceId: attId,
                userId: changed['user_id'] as String,
                status: changed['status'] as String? ?? 'absent',
                gpsFlag: changed['gps_flag'] as String? ?? 'none',
                serial: (s.lastChange?.serial ?? 0) + 1,
              ),
      );
    case 'attendance.closed' when attId != null:
      final cur = s.attendance[attId];
      return cur == null ? s : s.copyWith(attendance: att((m) => m[attId] = cur.copyWith(phase: 'closing')));
    case 'attendance.settled' when attId != null:
      return s.copyWith(attendance: att((m) => m.remove(attId)), settledRevision: s.settledRevision + 1);
    default:
      return s;
  }
}
