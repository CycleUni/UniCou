import 'live/activity.dart';
import 'live/attendance.dart';
import 'live/draw.dart';
import 'live/feedback.dart';
import 'live/monitor.dart';
import 'live/pulse.dart';
import 'live/qa.dart';
import 'live_socket.dart';

export 'live/activity.dart';
export 'live/activity_reducer.dart' show reduceActivities;
export 'live/attendance.dart';
export 'live/attendance_reducer.dart' show reduceAttendance;
export 'live/changed.dart' show courseChangedScopes, reduceCourseChanged;
export 'live/codec.dart' show liveCounts, liveInt, liveIntOrNull, liveMap;
export 'live/content.dart';
export 'live/draw.dart';
export 'live/feedback.dart';
export 'live/monitor.dart';
export 'live/pulse.dart';
export 'live/qa.dart';
export 'live/reduce.dart' show reduceLive;

/// Everything live about one course, folded from envelopes by [reduceLive] (which delegates to one reducer per
/// module under `live/`).
class LiveState {
  const LiveState({
    this.status = LiveStatus.idle,
    this.degraded = false,
    this.stalled = false,
    this.stop = LiveStop.none,
    this.offsetMs = 0,
    this.synced = false,
    this.attendance = const {},
    this.activities = const {},
    this.lastChange,
    this.attendanceChanges = const {},
    this.settledRevision = 0,
    this.closedRevision = 0,
    this.lastActivityChange,
    this.settled = const {},
    this.settlements = const {},
    this.resyncRevision = 0,
    this.changedRevision = const {},
    this.changedId = const {},
    this.changedRev = const {},
    this.reconnectRevision = 0,
    this.lastDraw,
    this.feedback = const LiveFeedback(),
    this.pulse = const LivePulse(),
    this.qa = const LiveQa(),
    this.monitor = const {},
    this.examWindows = const {},
  });

  final LiveStatus status;

  /// WS failed ≥ 3 times in a row: show the banner, poll `GET /live` (SDD §10.8).
  final bool degraded;

  /// Degraded and the automatic tries are used up: nothing refreshes until the user presses retry.
  final bool stalled;
  final LiveStop stop;

  /// server − local (ms): countdowns use `now + offsetMs` (C-SYS-03).
  final int offsetMs;

  /// A snapshot (WS or poll) has been applied at least once.
  final bool synced;
  final Map<String, LiveAttendance> attendance;
  final Map<String, LiveActivity> activities;
  final AttendanceChange? lastChange;

  /// The latest change of each record (sheet id, then student id) of the live sheets, so that a list which was still loading, or
  /// not there, can catch up. Gone with the sheet: from then on the stored records are the truth.
  final Map<String, Map<String, AttendanceChange>> attendanceChanges;

  /// Bumped on `*.settled` / `*.opened`: lists read from D1 should refetch (staff pages).
  final int settledRevision;

  /// Bumped only when an attendance sheet or activity settles / closes (not on open): stats views re-read when next seen.
  final int closedRevision;

  /// The latest activity (not attendance) to open or settle: students' lists patch their row from it.
  final ActivityChange? lastActivityChange;

  /// Activities that settled while this device watched them, as last seen with the settlement's key, counts and
  /// marks (phase `closed`): a student's page stays on the question instead of re-reading it. The newest few only.
  final Map<String, LiveActivity> settled;

  /// Entities whose settlement this device is tracking (stopped here, or seen closing), keyed by
  /// `EntitySettlement.settlementKey(kind, id)`: pending rows show as settling in their list, failed
  /// rows show a settlement failure with a retry. Cleared by the entity's `*.settled`, by a snapshot that no longer
  /// carries it, or by it opening again. Read one with [settlementFor], never by bare id.
  final Map<String, EntitySettlement> settlements;

  /// Bumped by a snapshot after the first: the socket came back from a gap too long to replay, so what lists read
  /// from D1 may have changed meanwhile.
  final int resyncRevision;

  /// `course.changed` hints by scope (docs/02-SDD.md 9.4.3): how many this socket has heard (absent = none yet), the id the last one
  /// named ('' = the whole scope) and its `rev` (0 = none). Screens listen with `listenCourseChanged`, not by reading these.
  final Map<String, int> changedRevision;
  final Map<String, String> changedId;
  final Map<String, int> changedRev;

  /// Bumped each time the socket is open again after having been open before. Content events (announcements, discussions,
  /// messages) are never replayed, so the lists open on screen read themselves once more.
  final int reconnectRevision;

  /// Most recent draw pushed to this course.
  final LiveDraw? lastDraw;

  final LiveFeedback feedback;
  final LivePulse pulse;
  final LiveQa qa;

  /// Exam proctoring by activity id (staff only; SDD §22.28).
  final Map<String, LiveMonitor> monitor;

  /// Latest `exam.window` by activity id (T-EXAM-14).
  final Map<String, ExamWindowSignal> examWindows;

  int serverNow([DateTime? local]) => (local ?? DateTime.now()).millisecondsSinceEpoch + offsetMs;

  /// The sheet still taking check-ins, if any. A settling sheet is NOT current: the console falls
  /// back to the history list, where its pending settlement row shows as settling or
  /// settlement-failed instead of trapping the teacher on the settling panel.
  LiveAttendance? get openAttendance {
    for (final a in attendance.values) {
      if (a.isOpen) return a;
    }
    return null;
  }

  /// Open, or settling after the teacher stopped it: the student's check-in page keeps showing
  /// this sheet (and their receipt on it) until settlement removes it. Staff surfaces use
  /// [openAttendance] instead, so they are never trapped on the settling panel.
  LiveAttendance? get openOrSettlingAttendance {
    LiveAttendance? settling;
    for (final a in attendance.values) {
      if (a.isOpen) return a;
      settling ??= a;
    }
    return settling;
  }

  /// The tracked settlement of one entity (`activity` / `attendance`, id), if any.
  EntitySettlement? settlementFor(String kind, String id) => settlements[EntitySettlement.settlementKey(kind, id)];

  /// Every tracked settlement of [kind], oldest first (for pending rows above a list).
  List<EntitySettlement> settlementsOf(String kind) => [
    for (final s in settlements.values)
      if (s.kind == kind) s,
  ]..sort((a, b) => a.startedAtMs.compareTo(b.startedAtMs));

  /// Any settlement still pending (not failed): degraded polling must keep hearing about it.
  bool get hasPendingSettlement => settlements.values.any((s) => !s.failed);

  /// An open sheet this student has not signed yet: drives the course "attendance" dot and the Live prompt.
  LiveAttendance? get pendingCheckIn {
    for (final a in attendance.values) {
      if (a.isOpen && !(a.mine?.checkedIn ?? false)) return a;
    }
    return null;
  }

  LiveState copyWith({
    LiveStatus? status,
    bool? degraded,
    bool? stalled,
    LiveStop? stop,
    int? offsetMs,
    bool? synced,
    Map<String, LiveAttendance>? attendance,
    Map<String, LiveActivity>? activities,
    AttendanceChange? lastChange,
    Map<String, Map<String, AttendanceChange>>? attendanceChanges,
    int? settledRevision,
    int? closedRevision,
    ActivityChange? lastActivityChange,
    Map<String, LiveActivity>? settled,
    Map<String, EntitySettlement>? settlements,
    int? resyncRevision,
    Map<String, int>? changedRevision,
    Map<String, String>? changedId,
    Map<String, int>? changedRev,
    int? reconnectRevision,
    LiveDraw? lastDraw,
    LiveFeedback? feedback,
    LivePulse? pulse,
    LiveQa? qa,
    Map<String, LiveMonitor>? monitor,
    Map<String, ExamWindowSignal>? examWindows,
  }) => LiveState(
    status: status ?? this.status,
    degraded: degraded ?? this.degraded,
    stalled: stalled ?? this.stalled,
    stop: stop ?? this.stop,
    offsetMs: offsetMs ?? this.offsetMs,
    synced: synced ?? this.synced,
    attendance: attendance ?? this.attendance,
    activities: activities ?? this.activities,
    lastChange: lastChange ?? this.lastChange,
    attendanceChanges: attendanceChanges ?? this.attendanceChanges,
    settledRevision: settledRevision ?? this.settledRevision,
    closedRevision: closedRevision ?? this.closedRevision,
    lastActivityChange: lastActivityChange ?? this.lastActivityChange,
    settled: settled ?? this.settled,
    settlements: settlements ?? this.settlements,
    resyncRevision: resyncRevision ?? this.resyncRevision,
    changedRevision: changedRevision ?? this.changedRevision,
    changedId: changedId ?? this.changedId,
    changedRev: changedRev ?? this.changedRev,
    reconnectRevision: reconnectRevision ?? this.reconnectRevision,
    lastDraw: lastDraw ?? this.lastDraw,
    feedback: feedback ?? this.feedback,
    pulse: pulse ?? this.pulse,
    qa: qa ?? this.qa,
    monitor: monitor ?? this.monitor,
    examWindows: examWindows ?? this.examWindows,
  );
}
