import 'codec.dart';

/// How many settled activities a course's state keeps (pages left open on them).
const settledKept = 10;

/// [m] with [a] as its newest entry, the oldest dropped past [settledKept].
Map<String, LiveActivity> keepNewestSettled(Map<String, LiveActivity> m, String id, LiveActivity a) {
  m[id] = a;
  while (m.length > settledKept) {
    m.remove(m.keys.first);
  }
  return m;
}

/// Phases in which an activity has stopped accepting answers but its results are not settled yet.
const settlingPhases = {'closing', 'flushing', 'flush_failed'};

/// One entity's settlement as this device tracks it after it was stopped: pending until its
/// `*.settled` event (or a snapshot without the entity) clears it, failed when the close request
/// failed, the flush failed, or settlement timed out — the list row then offers a retry instead of
/// leaving the teacher on a settling screen. [kind] is `activity` (questions, exams, peer reviews,
/// slide / remote questions — all activities) or `attendance`; [id] and the [title] snapshot let a
/// pending row render even after the entity has left the live state. Kept in [LiveState] keyed by
/// [key] (`kind:id`) so it survives leaving the console for the list; the server phase (`closing` /
/// `flushing` / `flush_failed`) and the REST status remain the authority and re-derive the same row
/// state after a reload.
class EntitySettlement {
  const EntitySettlement({
    required this.startedAtMs,
    this.kind = 'activity',
    this.id = '',
    this.title = '',
    this.failed = false,
    this.error,
    this.inFlight = false,
  });

  /// `activity` / `attendance`.
  final String kind;
  final String id;

  /// Title as it was when stopping began (the entity itself may already be gone from live state).
  final String title;

  /// The [LiveState.settlements] map key for this entity.
  String get key => settlementKey(kind, id);

  static String settlementKey(String kind, String id) => '$kind:$id';

  /// When this device first saw it stop (server time when known, else local epoch ms).
  final int startedAtMs;
  final bool failed;

  /// The close failure to describe on the row; null for a server-reported `flush_failed`,
  /// a [SettlementTimeout] when settlement did not finish in time.
  final Object? error;

  /// The close request itself is still in flight: a snapshot taken before it landed (the entity
  /// still open, or already gone) must not clear the optimistic pending row.
  final bool inFlight;

  EntitySettlement copyWith({String? title, bool? failed, Object? error, bool clearError = false, bool? inFlight}) => EntitySettlement(
    startedAtMs: startedAtMs,
    kind: kind,
    id: id,
    title: title ?? this.title,
    failed: failed ?? this.failed,
    error: clearError ? null : (error ?? this.error),
    inFlight: inFlight ?? this.inFlight,
  );
}

/// Settlement did not finish within the frontend timeout; the row shows a settlement failure with
/// a retry.
class SettlementTimeout implements Exception {
  const SettlementTimeout();
}

/// A live activity run (M3 uses the details).
class LiveActivity {
  const LiveActivity({
    required this.id,
    required this.runNo,
    required this.phase,
    this.title = '',
    this.anonymous = false,
    this.allowRevise = false,
    this.revealed = false,
    this.showNames = false,
    this.openedAt = 0,
    this.endsAt,
    this.items = const [],
    this.mine = const {},
    this.answeredCount,
    this.rosterCount,
    this.stats,
    this.kind = 'question',
    this.answerMode = 'individual',
    this.group,
    this.submissionRev = 0,
    this.peer,
    this.submittedCount,
    this.myWindowState,
    this.myEndsAt,
    this.endedReason,
    this.sebLocked = false,
    this.confidence = false,
    this.reason = false,
    this.discussionEndsAt,
    this.revoted = false,
    this.held = false,
    this.myCorrect,
    this.timing,
    this.durationSec,
    this.latestEndAt,
    this.review,
    this.handedIn = false,
  });

  factory LiveActivity.fromJson(Map<String, dynamic> j, {String? phase}) => LiveActivity(
    id: j['activity_id'] as String,
    runNo: liveInt(j['run_no'], 1),
    phase: phase ?? j['phase'] as String? ?? 'open',
    title: j['title'] as String? ?? '',
    anonymous: j['anonymous'] == true,
    // An exam's hand-in is final, whatever an older server says.
    allowRevise: j['allow_revise'] == true && j['kind'] != 'exam',
    revealed: j['revealed'] == true,
    showNames: j['show_names'] == true,
    openedAt: liveInt(j['opened_at']),
    endsAt: liveIntOrNull(j['ends_at']),
    items: [for (final i in (j['items'] as List<dynamic>? ?? const [])) liveMap(i)],
    mine: {
      for (final m in (j['mine'] as List<dynamic>? ?? const []))
        if (m is Map) '${m['item_id']}': liveInt(m['rev']),
    },
    answeredCount: liveIntOrNull(j['answered_count']),
    rosterCount: liveIntOrNull(j['roster_count']),
    kind: j['kind'] as String? ?? 'question',
    answerMode: j['answer_mode'] as String? ?? 'individual',
    group: j['group'] is Map ? liveMap(j['group']) : null,
    peer: j['peer'] is Map ? liveMap(j['peer']) : null,
    submittedCount: liveIntOrNull(j['submitted_count']),
    myWindowState: j['my_window'] is Map ? (j['my_window'] as Map)['state'] as String? : null,
    myEndsAt: liveIntOrNull(j['my_ends_at']),
    endedReason: j['ended_reason'] as String?,
    sebLocked: j['seb_locked'] == true,
    confidence: j['confidence'] == true,
    reason: j['reason'] == true,
    discussionEndsAt: parseDiscussionEnd(j),
    held: j['held'] == true,
    revoted: (j['mine'] as List<dynamic>? ?? const []).any((m) => m is Map && m['revoted'] == true),
    myCorrect: parseMarks(j['my_correct']),
    timing: j['timing'] as String?,
    durationSec: liveIntOrNull(j['duration_sec']),
    latestEndAt: liveIntOrNull(j['latest_end_at']),
    review: j['review'] as String?,
    handedIn: j['handed_in'] == true,
  );

  /// `my_correct` (item id → mark, null = not markable), or null when the event carried none.
  static Map<String, bool?>? parseMarks(Object? v) => v is Map ? {for (final e in v.entries) '${e.key}': e.value as bool?} : null;

  static int? parseDiscussionEnd(Map<String, dynamic> j) =>
      j['two_round'] is Map ? liveIntOrNull((j['two_round'] as Map)['discussion_ends_at']) : null;

  final String id;
  final int runNo;
  final String phase;
  final String title;
  final bool anonymous;
  final bool allowRevise;
  final bool revealed;
  final bool showNames;
  final int openedAt;
  final int? endsAt;

  /// Public items (correct answers only for staff or after reveal).
  final List<Map<String, dynamic>> items;

  /// item id → rev of my accepted answer.
  final Map<String, int> mine;
  final int? answeredCount;

  /// How many could answer (students, or groups); null until the server said so.
  final int? rosterCount;

  /// Latest `stats.update` payload.
  final Map<String, dynamic>? stats;

  /// `question` / `quick` / `set`.
  final String kind;

  /// `individual` / `group` (T-QST-09).
  final String answerMode;

  /// Student snapshot of a group activity: `{group_id, group_name}` (null: none known / in no group).
  final Map<String, dynamic>? group;

  /// Rev of my (group's) last accepted set submission (`submission.accepted`).
  final int submissionRev;

  /// M5-F05 peer reviews: `{mode, criteria, targets, my_group?, reviewed?, reviewer_count?}` (raw).
  final Map<String, dynamic>? peer;

  /// Exam (staff): papers handed in so far (`exam.submitted`).
  final int? submittedCount;

  /// Exam (student copy, SDD §22.32.3): my window's state (`class` / `extended` / `makeup` / `pending` / `ended`) and
  /// my deadline (`my_ends_at`; null with a state = no countdown). Null state = not sent (no exam / staff).
  final String? myWindowState;
  final int? myEndsAt;

  /// Exam (student copy): `time_up` when my time is over while others may still write.
  final String? endedReason;

  /// Student copy of an activity that requires Safe Exam Browser: the live channel carries no [items]; they are read
  /// over REST, which checks SEB (docs/05-seb-api.md §3).
  final bool sebLocked;

  /// The push does not carry my questions: SEB keeps them back, or a numeric item's values are mine alone (P1-6).
  bool get needsRest => sebLocked || items.any((i) => i['pending_values'] == true);

  /// SDD §22.49: answers carry a confidence level.
  final bool confidence;

  /// SDD §22.54.3: answers may carry a one-line reason.
  final bool reason;

  /// Peer instruction: set once the discussion started; the second vote opens at this server time.
  final int? discussionEndsAt;

  /// Student: I already voted in the second round.
  final bool revoted;

  /// SDD §22.57.2: the teacher stopped taking answers to decide what to do next; the question is still up.
  final bool held;

  /// Student copy: my (group's) marks by item id, sent with the key (reveal, a changed key, settlement); null when the
  /// latest such event carried none (not answered yet, an exam, a replay after the run left the live store).
  final Map<String, bool?>? myCorrect;

  /// Exam whose time counts from each student's own start: `personal`, its length (added time included) and its class
  /// end (null = none). Null [timing]: the class's time counts. [myEndsAt] is null until the student starts.
  final String? timing;
  final int? durationSec;
  final int? latestEndAt;

  bool get isPersonal => timing == 'personal';

  /// Exam (student copy, snapshot only): what is shown after it, `full` / `paper` / `score`.
  final String? review;

  /// Exam (student copy): my paper is in, as the server says. An exam that shows no question afterwards has no [mine] to
  /// tell it by.
  final bool handedIn;

  /// My deadline: `my_ends_at` once the server sent my window, else the class's.
  int? get studentEndsAt => myWindowState != null ? myEndsAt : endsAt;

  bool get isOpen => phase == 'open';
  bool get isSettling => settlingPhases.contains(phase);
  bool get isSet => kind == 'set';
  bool get isExam => kind == 'exam';
  bool get isGroup => answerMode == 'group';

  LiveActivity copyWith({
    int? runNo,
    String? phase,
    bool? allowRevise,
    bool? revealed,
    bool? showNames,
    int? endsAt,
    List<Map<String, dynamic>>? items,
    Map<String, int>? mine,
    int? answeredCount,
    int? rosterCount,
    Map<String, dynamic>? stats,
    bool clearStats = false,
    int? submissionRev,
    Map<String, dynamic>? peer,
    int? submittedCount,
    String? myWindowState,
    int? myEndsAt,
    bool clearMyEndsAt = false,
    String? endedReason,
    bool clearEndedReason = false,
    bool? sebLocked,
    bool? confidence,
    bool? reason,
    int? discussionEndsAt,
    bool? revoted,
    bool? held,
    bool clearEndsAt = false,
    Map<String, bool?>? myCorrect,
    ({String? timing, int? durationSec, int? latestEndAt})? time,
    bool? handedIn,
  }) => LiveActivity(
    id: id,
    runNo: runNo ?? this.runNo,
    phase: phase ?? this.phase,
    title: title,
    anonymous: anonymous,
    allowRevise: allowRevise ?? this.allowRevise,
    revealed: revealed ?? this.revealed,
    showNames: showNames ?? this.showNames,
    openedAt: openedAt,
    endsAt: clearEndsAt ? null : endsAt ?? this.endsAt,
    items: items ?? this.items,
    mine: mine ?? this.mine,
    answeredCount: answeredCount ?? this.answeredCount,
    rosterCount: rosterCount ?? this.rosterCount,
    stats: clearStats ? null : (stats ?? this.stats),
    kind: kind,
    answerMode: answerMode,
    group: group,
    submissionRev: submissionRev ?? this.submissionRev,
    peer: peer ?? this.peer,
    submittedCount: submittedCount ?? this.submittedCount,
    myWindowState: myWindowState ?? this.myWindowState,
    myEndsAt: clearMyEndsAt ? null : (myEndsAt ?? this.myEndsAt),
    endedReason: clearEndedReason ? null : (endedReason ?? this.endedReason),
    sebLocked: sebLocked ?? this.sebLocked,
    confidence: confidence ?? this.confidence,
    reason: reason ?? this.reason,
    discussionEndsAt: discussionEndsAt ?? this.discussionEndsAt,
    held: held ?? this.held,
    revoted: revoted ?? this.revoted,
    myCorrect: myCorrect ?? this.myCorrect,
    timing: time == null ? timing : time.timing,
    durationSec: time == null ? durationSec : time.durationSec,
    latestEndAt: time == null ? latestEndAt : time.latestEndAt,
    review: review,
    handedIn: handedIn ?? this.handedIn,
  );
}

/// The latest activity that opened or settled, so a student's list can patch its row instead of re-reading the
/// list: every student of a class hears it at the same moment. [serial] grows with every event.
class ActivityChange {
  const ActivityChange({required this.activityId, required this.opened, required this.serial, this.title, this.kind});
  final String activityId;

  /// Opened (else settled).
  final bool opened;

  /// From the live copy; null when this device never had it (settled before it connected).
  final String? title;
  final String? kind;
  final int serial;
}

/// The latest `exam.window` (T-EXAM-14, SDD §22.32.12): a student's window changed or a make-up began. Staff get every
/// student's; a student only their own. [serial] grows with every event so listeners see repeats.
class ExamWindowSignal {
  const ExamWindowSignal({required this.userId, required this.serial, this.runNo = 1, this.state, this.myEndsAt});

  final String userId;
  final int runNo;
  final String? state;
  final int? myEndsAt;
  final int serial;
}
