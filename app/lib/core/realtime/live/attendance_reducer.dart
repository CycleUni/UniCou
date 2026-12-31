import '../live_socket.dart';
import '../live_state.dart';

/// Attendance sheets: snapshot, opened / updated / closed / settled. Opening and settling bump
/// [LiveState.settledRevision] so staff lists re-read. Settlement tracking mirrors
/// `activity_reducer.dart`: a closing sheet registers a pending (kind `attendance`) settlement row,
/// `flush_failed` / settle-delayed marks it failed with a retry, and settled / reopened / absent
/// from a snapshot clears it — so stopping attendance never traps the teacher on a settling panel.
///
/// The records changed on each sheet are kept in [LiveState.attendanceChanges] for as long as the sheet is live.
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
      final sheets = {
        for (final a in (d['attendance'] as List<dynamic>? ?? const []))
          if (a is Map) (a['attendance_id'] as String): LiveAttendance.fromJson(liveMap(a)),
      };
      // Settlement tracking follows the snapshot (the degraded-poll path), as for activities:
      // closing / flushing is pending, flush_failed is failed, open again clears it, and a tracked
      // sheet the snapshot no longer carries settled while this device was away. An entry whose
      // close request is still in flight is left alone: the snapshot may predate it.
      final settlements = {...s.settlements};
      var settledWhileAway = false;
      for (final a in sheets.values) {
        final key = EntitySettlement.settlementKey('attendance', a.id);
        final cur = settlements[key];
        if (cur?.inFlight == true) continue;
        if (a.phase == 'flush_failed') {
          settlements[key] = (cur ?? EntitySettlement(startedAtMs: e.ts, kind: 'attendance', id: a.id, title: a.title)).copyWith(
            failed: true,
            clearError: true,
            title: a.title.isEmpty ? null : a.title,
          );
        } else if (a.isSettling) {
          settlements.putIfAbsent(key, () => EntitySettlement(startedAtMs: e.ts, kind: 'attendance', id: a.id, title: a.title));
        } else if (a.isOpen) {
          settlements.remove(key);
        }
      }
      for (final entry in settlements.entries.toList()) {
        if (entry.value.kind == 'attendance' && !sheets.containsKey(entry.value.id) && entry.value.inFlight != true) {
          settlements.remove(entry.key);
          settledWhileAway = true;
        }
      }
      return s.copyWith(
        attendance: sheets,
        attendanceChanges: _changesWhere(s, sheets.containsKey),
        settlements: settlements,
        settledRevision: settledWhileAway ? s.settledRevision + 1 : null,
        closedRevision: settledWhileAway ? s.closedRevision + 1 : null,
      );
    case 'attendance.opened' when attId != null:
      return s.copyWith(
        attendance: att((m) => m[attId] = LiveAttendance.fromJson(d, phase: 'open')),
        settledRevision: s.settledRevision + 1,
        settlements: s.settlementFor('attendance', attId) == null
            ? null
            : ({...s.settlements}..remove(EntitySettlement.settlementKey('attendance', attId))),
      );
    case 'attendance.updated' when attId != null:
      final cur = s.attendance[attId];
      final changedJson = liveMap(d['changed']);
      final changed = changedJson.isEmpty ? null : AttendanceChange.fromJson(attId, changedJson, serial: (s.lastChange?.serial ?? 0) + 1);
      final known = s.attendanceChanges[attId];
      // A full state can also report the settling phase (closing / flushing / flush_failed).
      final phase = d['phase'] as String?;
      final settleKey = EntitySettlement.settlementKey('attendance', attId);
      final settlements = switch (phase) {
        'flush_failed' => {
          ...s.settlements,
          settleKey:
              (s.settlements[settleKey] ?? EntitySettlement(startedAtMs: e.ts, kind: 'attendance', id: attId, title: cur?.title ?? ''))
                  .copyWith(failed: true, clearError: true),
        },
        'closing' || 'flushing' when !s.settlements.containsKey(settleKey) => {
          ...s.settlements,
          settleKey: EntitySettlement(startedAtMs: e.ts, kind: 'attendance', id: attId, title: cur?.title ?? ''),
        },
        _ => null,
      };
      return s.copyWith(
        attendance: cur == null
            ? null
            : att(
                (m) => m[attId] = cur.copyWith(
                  phase: const {'closing', 'flushing', 'flush_failed'}.contains(phase) ? phase : null,
                  counts: d['counts'] is Map ? liveCounts(d['counts']) : null,
                ),
              ),
        settlements: settlements,
        lastChange: changed,
        attendanceChanges: changed == null || !changed.replaces(known?[changed.userId])
            ? null
            : {
                ...s.attendanceChanges,
                attId: {...?known, changed.userId: changed},
              },
      );
    case 'attendance.closed' when attId != null:
      final cur = s.attendance[attId];
      if (cur == null) return s;
      return s.copyWith(
        attendance: att((m) => m[attId] = cur.copyWith(phase: 'closing')),
        // Track the settlement even when another device stopped it: the history row shows as settling
        // until `attendance.settled` clears it. A failed entry stays failed until a retry.
        settlements: s.settlementFor('attendance', attId) != null
            ? null
            : {
                ...s.settlements,
                EntitySettlement.settlementKey('attendance', attId): EntitySettlement(
                  startedAtMs: e.ts,
                  kind: 'attendance',
                  id: attId,
                  title: cur.title,
                ),
              },
      );
    // The flush has been retrying past the server's limit (staff only), if the server sends it for
    // attendance as it does for activities: the row offers a retry instead of spinning on settling.
    case 'attendance.settle_delayed' when attId != null:
      final key = EntitySettlement.settlementKey('attendance', attId);
      final cur =
          s.settlements[key] ?? EntitySettlement(startedAtMs: e.ts, kind: 'attendance', id: attId, title: s.attendance[attId]?.title ?? '');
      return s.copyWith(settlements: {...s.settlements, key: cur.copyWith(failed: true, clearError: true)});
    case 'attendance.settled' when attId != null:
      return s.copyWith(
        attendance: att((m) => m.remove(attId)),
        attendanceChanges: _changesWhere(s, (id) => id != attId),
        settledRevision: s.settledRevision + 1,
        closedRevision: s.closedRevision + 1,
        settlements: s.settlementFor('attendance', attId) == null
            ? null
            : ({...s.settlements}..remove(EntitySettlement.settlementKey('attendance', attId))),
      );
    default:
      return s;
  }
}

/// The kept changes of the sheets [keep] names; null (nothing to copy) when that is all of them.
Map<String, Map<String, AttendanceChange>>? _changesWhere(LiveState s, bool Function(String id) keep) =>
    s.attendanceChanges.keys.every(keep)
    ? null
    : {
        for (final e in s.attendanceChanges.entries)
          if (keep(e.key)) e.key: e.value,
      };
