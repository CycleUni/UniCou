import '../live_socket.dart' show LiveEnvelope;
import 'codec.dart';

/// One stored proctoring event (T-EXAM-09, S-EXAM-03; SDD §22.28): a leave (how long, suspicious when
/// longer than the threshold, D-07) or a second device. [receivedAt] is the server's time (what counts);
/// [leftAt] / [returnedAt] are the student's device clock, for reference only.
class MonitorEvent {
  const MonitorEvent({
    required this.id,
    required this.kind,
    required this.userId,
    required this.displayName,
    required this.receivedAt,
    this.seatNo,
    this.studentNo,
    this.leftAt,
    this.returnedAt,
    this.durationMs,
    this.suspicious = false,
    this.deviceCount,
    this.action,
    this.count,
    this.picker = false,
    this.noReturn = false,
    this.afterSubmit = false,
    this.internal = false,
  });

  factory MonitorEvent.fromJson(Map<String, dynamic> j) => MonitorEvent(
    id: j['id'] as String? ?? '',
    kind: j['kind'] as String? ?? 'leave',
    userId: j['user_id'] as String? ?? '',
    displayName: j['display_name'] as String? ?? '',
    seatNo: liveIntOrNull(j['seat_no']),
    studentNo: j['student_no'] as String?,
    receivedAt: liveInt(j['received_at']),
    leftAt: liveIntOrNull(j['left_at']),
    returnedAt: liveIntOrNull(j['returned_at']),
    durationMs: liveIntOrNull(j['duration_ms']),
    suspicious: j['suspicious'] == true,
    deviceCount: liveIntOrNull(j['device_count']),
    action: j['action'] as String?,
    count: liveIntOrNull(j['count']),
    picker: j['picker'] == true,
    noReturn: j['no_return'] == true,
    afterSubmit: j['after_submit'] == true,
    internal: j['internal'] == true,
  );

  final String id;

  /// `leave`, `multi_device`, or a signal (migration 0154): `clipboard`, `fullscreen_exit`, `blur`, `multi_window`,
  /// `screenshot`, `recording`, `no_fullscreen`, `picker`, `print`, `multi_screen`.
  final String kind;
  final String userId;
  final String displayName;
  final int? seatNo;
  final String? studentNo;
  final int receivedAt;
  final int? leftAt;
  final int? returnedAt;

  /// Null: how long is not known.
  final int? durationMs;
  final bool suspicious;
  final int? deviceCount;

  /// clipboard: `paste` / `copy` / `cut` / `drop`. no_fullscreen: `unsupported` when the browser has none.
  final String? action;

  /// A signal: how many the device folded into it.
  final int? count;

  /// A leave that began in UniCou's own camera / file picker and outlasted its allowance.
  final bool picker;

  /// A leave the device never came back from.
  final bool noReturn;

  /// Happened after the hand-in, while the paper could still be changed.
  final bool afterSubmit;

  /// A paste of text copied on this paper.
  final bool internal;

  bool get isMultiDevice => kind == 'multi_device';

  /// Neither a leave nor a second device: one of the folded signals.
  bool get isSignal => kind != 'leave' && kind != 'multi_device';
}

/// Live proctoring of one exam for staff (SDD §22.28): [rev] bumps with every stored event (panels re-read
/// the log), [latest] is the newest pushed event, [away] the students whose paper is off screen right now
/// (user id → name; live only, cleared when they come back).
class LiveMonitor {
  const LiveMonitor({this.rev = 0, this.latest, this.away = const {}});

  final int rev;
  final MonitorEvent? latest;
  final Map<String, String> away;
}

/// Folds exam proctoring events (SDD §22.28) into the per-activity monitors: a stored event, and the live
/// "off the paper right now" signal.
Map<String, LiveMonitor> reduceMonitor(Map<String, LiveMonitor> monitor, LiveEnvelope e) {
  final d = e.data;
  final actId = d['activity_id'] as String?;
  switch (e.type) {
    case 'monitor.event' when actId != null && d['event'] is Map:
      final m = monitor[actId] ?? const LiveMonitor();
      final ev = MonitorEvent.fromJson(liveMap(d['event']));
      final away = ev.kind == 'leave' ? ({...m.away}..remove(ev.userId)) : m.away;
      return {...monitor, actId: LiveMonitor(rev: m.rev + 1, latest: ev, away: away)};
    case 'monitor.away' when actId != null && d['user_id'] is String:
      final m = monitor[actId] ?? const LiveMonitor();
      final uid = d['user_id'] as String;
      final away = d['away'] == true ? {...m.away, uid: d['display_name'] as String? ?? ''} : ({...m.away}..remove(uid));
      return {...monitor, actId: LiveMonitor(rev: m.rev, latest: m.latest, away: away)};
    default:
      return monitor;
  }
}
