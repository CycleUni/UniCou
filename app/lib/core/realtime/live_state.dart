import 'live_socket.dart';

int _int(Object? v, [int fallback = 0]) => v is num ? v.toInt() : fallback;
int? _intOrNull(Object? v) => v is num ? v.toInt() : null;
Map<String, int> _counts(Object? v) => v is Map ? {for (final e in v.entries) '${e.key}': _int(e.value)} : const {};
Map<String, dynamic> _map(Object? v) => v is Map ? Map<String, dynamic>.from(v) : const {};

/// How many settled activities a course's state keeps (pages left open on them).
const _settledKept = 10;

/// [m] with [a] as its newest entry, the oldest dropped past [_settledKept].
Map<String, LiveActivity> _keepNewest(Map<String, LiveActivity> m, String id, LiveActivity a) {
  m[id] = a;
  while (m.length > _settledKept) {
    m.remove(m.keys.first);
  }
  return m;
}

/// My own check-in on an open sheet (student view of the snapshot).
class MyCheckIn {
  const MyCheckIn({required this.status, this.checkedInAt, this.gpsFlag = 'none'});
  factory MyCheckIn.fromJson(Map<String, dynamic> j) => MyCheckIn(
    status: j['status'] as String? ?? 'absent',
    checkedInAt: _intOrNull(j['checked_in_at']),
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
    openedAt: _int(j['opened_at']),
    onTimeUntil: _int(j['on_time_until']),
    closesAt: _int(j['closes_at']),
    codeRequired: j['code_required'] == true,
    counts: j['counts'] is Map ? _counts(j['counts']) : null,
    mine: j['mine'] is Map ? MyCheckIn.fromJson(_map(j['mine'])) : null,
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
  });

  factory LiveActivity.fromJson(Map<String, dynamic> j, {String? phase}) => LiveActivity(
    id: j['activity_id'] as String,
    runNo: _int(j['run_no'], 1),
    phase: phase ?? j['phase'] as String? ?? 'open',
    title: j['title'] as String? ?? '',
    anonymous: j['anonymous'] == true,
    allowRevise: j['allow_revise'] == true,
    revealed: j['revealed'] == true,
    showNames: j['show_names'] == true,
    openedAt: _int(j['opened_at']),
    endsAt: _intOrNull(j['ends_at']),
    items: [for (final i in (j['items'] as List<dynamic>? ?? const [])) _map(i)],
    mine: {
      for (final m in (j['mine'] as List<dynamic>? ?? const []))
        if (m is Map) '${m['item_id']}': _int(m['rev']),
    },
    answeredCount: _intOrNull(j['answered_count']),
    kind: j['kind'] as String? ?? 'question',
    answerMode: j['answer_mode'] as String? ?? 'individual',
    group: j['group'] is Map ? _map(j['group']) : null,
    peer: j['peer'] is Map ? _map(j['peer']) : null,
    submittedCount: _intOrNull(j['submitted_count']),
    myWindowState: j['my_window'] is Map ? (j['my_window'] as Map)['state'] as String? : null,
    myEndsAt: _intOrNull(j['my_ends_at']),
    endedReason: j['ended_reason'] as String?,
    sebLocked: j['seb_locked'] == true,
    confidence: j['confidence'] == true,
    reason: j['reason'] == true,
    discussionEndsAt: _discussionEnd(j),
    held: j['held'] == true,
    revoted: (j['mine'] as List<dynamic>? ?? const []).any((m) => m is Map && m['revoted'] == true),
    myCorrect: _marks(j['my_correct']),
  );

  /// `my_correct` (item id → mark, null = not markable), or null when the event carried none.
  static Map<String, bool?>? _marks(Object? v) => v is Map ? {for (final e in v.entries) '${e.key}': e.value as bool?} : null;

  static int? _discussionEnd(Map<String, dynamic> j) =>
      j['two_round'] is Map ? _intOrNull((j['two_round'] as Map)['discussion_ends_at']) : null;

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

  /// My deadline: `my_ends_at` once the server sent my window, else the class's.
  int? get studentEndsAt => myWindowState != null ? myEndsAt : endsAt;

  bool get isOpen => phase == 'open';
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

/// The latest `draw.result` (T-INT-01/02, SDD §10.10): raw data plus `you`, with a serial per event.
class LiveDraw {
  const LiveDraw({required this.data, required this.serial});
  final Map<String, dynamic> data;
  final int serial;

  String get drawId => data['draw_id'] as String? ?? '';
}

/// Class feedback choices (D-17, SDD §22.18), in display order.
const feedbackChoices = ['ok', 'lost', 'fast', 'slow'];

/// One minute of the feedback trend: the shares after that minute's last change.
class FeedbackPoint {
  const FeedbackPoint({required this.at, required this.counts});
  factory FeedbackPoint.fromJson(Map<String, dynamic> j) => FeedbackPoint(at: _int(j['at']), counts: _counts(j['counts']));
  final int at;
  final Map<String, int> counts;
}

/// Class feedback (T-FBK-03, S-FBK-02; SDD §22.18). Staff get [counts] / [trend]; a student gets [mine].
class LiveFeedback {
  const LiveFeedback({
    this.open = false,
    this.openedAt,
    this.round = 0,
    this.counts = const {},
    this.responders = 0,
    this.trend = const [],
    this.mine,
    this.mineExpiresAt,
  });

  factory LiveFeedback.fromJson(Map<String, dynamic> j) {
    final mine = _map(j['mine']);
    return LiveFeedback(
      open: j['open'] == true,
      openedAt: _intOrNull(j['opened_at']),
      round: _int(j['round']),
      counts: _counts(j['counts']),
      responders: _int(j['responders']),
      trend: [
        for (final p in (j['trend'] as List<dynamic>? ?? const []))
          if (p is Map) FeedbackPoint.fromJson(_map(p)),
      ],
      mine: mine['choice'] as String?,
      mineExpiresAt: _intOrNull(mine['expires_at']),
    );
  }

  final bool open;
  final int? openedAt;
  final int round;
  final Map<String, int> counts;

  /// Students with a current choice: the denominator of every share.
  final int responders;
  final List<FeedbackPoint> trend;

  /// The student's own current choice (null: none, or it expired at [mineExpiresAt]).
  final String? mine;
  final int? mineExpiresAt;

  int count(String choice) => counts[choice] ?? 0;

  /// Whole-percent share of [choice] among [responders].
  int share(String choice) => responders == 0 ? 0 : (count(choice) * 100 / responders).round();

  /// [mine] unless it has expired by [serverNow].
  String? mineAt(int serverNow) => mine != null && (mineExpiresAt == null || mineExpiresAt! > serverNow) ? mine : null;

  LiveFeedback withMine(String? choice, int? expiresAt) => LiveFeedback(
    open: open,
    openedAt: openedAt,
    round: round,
    counts: counts,
    responders: responders,
    trend: trend,
    mine: choice,
    mineExpiresAt: choice == null ? null : expiresAt,
  );
}

/// The three axes of the 30-second pulse (SDD §22.57) and their choices, in display order.
const pulseAxes = {
  'understanding': ['clear', 'partly', 'lost'],
  'pace': ['slow', 'ok', 'fast'],
  'volume': ['quiet', 'ok', 'loud'],
};

/// One ended pulse: class totals only.
class PulseResult {
  const PulseResult({required this.round, required this.responders, this.counts, this.alerts = const []});

  factory PulseResult.fromJson(Map<String, dynamic> j) => PulseResult(
    round: _int(j['round']),
    responders: _int(j['responders']),
    counts: j['counts'] is Map ? {for (final e in _map(j['counts']).entries) e.key: _counts(e.value)} : null,
    alerts: [for (final a in (j['alerts'] as List<dynamic>? ?? const [])) '$a'],
  );

  final int round;
  final int responders;

  /// Null: too few answered for a breakdown.
  final Map<String, Map<String, int>>? counts;

  /// `reteach`, `slow_down`, `speed_up`, `louder`, `quieter`.
  final List<String> alerts;

  /// Whole-percent share of [choice] on [axis]; null without a breakdown.
  int? share(String axis, String choice) =>
      counts == null || responders == 0 ? null : ((counts![axis]?[choice] ?? 0) * 100 / responders).round();
}

/// The 30-second pulse (SDD §22.57). Staff get [responders] and [results]; a student gets [answered].
class LivePulse {
  const LivePulse({this.round = 0, this.endsAt, this.responders = 0, this.answered = false, this.results = const []});

  factory LivePulse.fromJson(Map<String, dynamic> j) {
    final running = _map(j['running']);
    return LivePulse(
      round: _int(j['round']),
      endsAt: _intOrNull(running['ends_at']),
      responders: _int(running['responders']),
      answered: running['answered'] == true,
      results: [
        for (final r in (j['results'] as List<dynamic>? ?? const []))
          if (r is Map) PulseResult.fromJson(_map(r)),
      ],
    );
  }

  final int round;

  /// Null: none is running.
  final int? endsAt;
  final int responders;
  final bool answered;

  /// Ended pulses of this class, oldest first.
  final List<PulseResult> results;

  bool runningAt(int serverNow) => endsAt != null && endsAt! > serverNow;

  LivePulse copyWith({int? responders, bool? answered}) => LivePulse(
    round: round,
    endsAt: endsAt,
    responders: responders ?? this.responders,
    answered: answered ?? this.answered,
    results: results,
  );
}

/// One question on the anonymous Q&A wall (T-INT-05/06, S-INT-03/04; SDD §22.21). Never the author:
/// a student only learns which questions are [mine] and which they [voted] for.
class QaQuestion {
  const QaQuestion({
    required this.id,
    required this.text,
    this.createdAt = 0,
    this.votes = 0,
    this.answered = false,
    this.pinned = false,
    this.hidden = false,
    this.mine = false,
    this.voted = false,
  });

  factory QaQuestion.fromJson(Map<String, dynamic> j) => QaQuestion(
    id: j['id'] as String,
    text: j['text'] as String? ?? '',
    createdAt: _int(j['created_at']),
    votes: _int(j['votes']),
    answered: j['answered'] == true,
    pinned: j['pinned'] == true,
    hidden: j['hidden'] == true,
    mine: j['mine'] == true,
    voted: j['voted'] == true,
  );

  final String id;
  final String text;
  final int createdAt;
  final int votes;
  final bool answered;
  final bool pinned;

  /// Staff only: hidden from students.
  final bool hidden;
  final bool mine;
  final bool voted;

  QaQuestion copyWith({int? votes, bool? answered, bool? pinned, bool? hidden, bool? mine, bool? voted}) => QaQuestion(
    id: id,
    text: text,
    createdAt: createdAt,
    votes: votes ?? this.votes,
    answered: answered ?? this.answered,
    pinned: pinned ?? this.pinned,
    hidden: hidden ?? this.hidden,
    mine: mine ?? this.mine,
    voted: voted ?? this.voted,
  );

  /// A pushed copy of this question: the server's fields, this viewer's own flags kept (pushes carry none).
  QaQuestion mergedFrom(QaQuestion pushed) =>
      pushed.copyWith(mine: mine || pushed.mine, voted: voted || pushed.voted, hidden: pushed.hidden);
}

/// How the wall is listed: most upvoted (pinned first) or newest first.
enum QaSort { top, newest }

/// The anonymous Q&A wall (SDD §22.21): on / off and its questions.
class LiveQa {
  const LiveQa({this.open = false, this.openedAt, this.questions = const {}});

  factory LiveQa.fromJson(Map<String, dynamic> j) => LiveQa(
    open: j['open'] == true,
    openedAt: _intOrNull(j['opened_at']),
    questions: {
      for (final q in (j['questions'] as List<dynamic>? ?? const []))
        if (q is Map) (q['id'] as String): QaQuestion.fromJson(_map(q)),
    },
  );

  final bool open;
  final int? openedAt;
  final Map<String, QaQuestion> questions;

  /// Pinned first, then by [sort]; ties oldest first.
  List<QaQuestion> sorted(QaSort sort) => questions.values.toList()
    ..sort((a, b) {
      if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
      final byTime = a.createdAt.compareTo(b.createdAt);
      if (sort == QaSort.newest) return byTime != 0 ? -byTime : a.id.compareTo(b.id);
      if (a.votes != b.votes) return b.votes.compareTo(a.votes);
      return byTime != 0 ? byTime : a.id.compareTo(b.id);
    });

  LiveQa withQuestions(Map<String, QaQuestion> q) => LiveQa(open: open, openedAt: openedAt, questions: q);

  /// [q] in, merged with what this viewer already knew about it.
  LiveQa upsert(QaQuestion q) {
    final cur = questions[q.id];
    return withQuestions({...questions, q.id: cur == null ? q : cur.mergedFrom(q)});
  }

  LiveQa without(String id) => withQuestions({...questions}..remove(id));
}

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
  });

  factory MonitorEvent.fromJson(Map<String, dynamic> j) => MonitorEvent(
    id: j['id'] as String? ?? '',
    kind: j['kind'] as String? ?? 'leave',
    userId: j['user_id'] as String? ?? '',
    displayName: j['display_name'] as String? ?? '',
    seatNo: _intOrNull(j['seat_no']),
    studentNo: j['student_no'] as String?,
    receivedAt: _int(j['received_at']),
    leftAt: _intOrNull(j['left_at']),
    returnedAt: _intOrNull(j['returned_at']),
    durationMs: _intOrNull(j['duration_ms']),
    suspicious: j['suspicious'] == true,
    deviceCount: _intOrNull(j['device_count']),
    action: j['action'] as String?,
    count: _intOrNull(j['count']),
    picker: j['picker'] == true,
  );

  final String id;

  /// `leave`, `multi_device`, or a signal (migration 0154): `clipboard`, `fullscreen_exit`, `blur`, `multi_window`,
  /// `screenshot`, `recording`.
  final String kind;
  final String userId;
  final String displayName;
  final int? seatNo;
  final String? studentNo;
  final int receivedAt;
  final int? leftAt;
  final int? returnedAt;
  final int? durationMs;
  final bool suspicious;
  final int? deviceCount;

  /// clipboard: `paste` / `copy` / `cut`.
  final String? action;

  /// A signal: how many the device folded into it.
  final int? count;

  /// A leave that began in UniCou's own camera / file picker and outlasted its allowance.
  final bool picker;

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

/// Everything live about one course, folded from envelopes by [reduceLive].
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
    this.settledRevision = 0,
    this.lastActivityChange,
    this.settled = const {},
    this.resyncRevision = 0,
    this.rosterRevision = 0,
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

  /// Bumped on `*.settled` / `*.opened`: lists read from D1 should refetch (staff pages).
  final int settledRevision;

  /// The latest activity (not attendance) to open or settle: students' lists patch their row from it.
  final ActivityChange? lastActivityChange;

  /// Activities that settled while this device watched them, as last seen with the settlement's key, counts and
  /// marks (phase `closed`): a student's page stays on the question instead of re-reading it. The newest few only.
  final Map<String, LiveActivity> settled;

  /// Bumped by a snapshot after the first: the socket came back from a gap too long to replay, so what lists read
  /// from D1 may have changed meanwhile.
  final int resyncRevision;
  final int rosterRevision;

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

  LiveAttendance? get openAttendance {
    for (final a in attendance.values) {
      if (a.isOpen) return a;
    }
    return attendance.values.isEmpty ? null : attendance.values.first;
  }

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
    int? settledRevision,
    ActivityChange? lastActivityChange,
    Map<String, LiveActivity>? settled,
    int? resyncRevision,
    int? rosterRevision,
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
    settledRevision: settledRevision ?? this.settledRevision,
    lastActivityChange: lastActivityChange ?? this.lastActivityChange,
    settled: settled ?? this.settled,
    resyncRevision: resyncRevision ?? this.resyncRevision,
    rosterRevision: rosterRevision ?? this.rosterRevision,
    lastDraw: lastDraw ?? this.lastDraw,
    feedback: feedback ?? this.feedback,
    pulse: pulse ?? this.pulse,
    qa: qa ?? this.qa,
    monitor: monitor ?? this.monitor,
    examWindows: examWindows ?? this.examWindows,
  );
}

/// Pure fold of one server message into the state (unit-tested without sockets).
LiveState reduceLive(LiveState s, LiveEnvelope e) {
  final d = e.data;
  Map<String, LiveAttendance> att([void Function(Map<String, LiveAttendance>)? f]) {
    final m = Map<String, LiveAttendance>.of(s.attendance);
    f?.call(m);
    return m;
  }

  Map<String, LiveActivity> act([void Function(Map<String, LiveActivity>)? f]) {
    final m = Map<String, LiveActivity>.of(s.activities);
    f?.call(m);
    return m;
  }

  final attId = d['attendance_id'] as String?;
  final actId = d['activity_id'] as String?;
  switch (e.type) {
    case 'snapshot':
      return s.copyWith(
        synced: true,
        resyncRevision: s.synced ? s.resyncRevision + 1 : null,
        attendance: {
          for (final a in (d['attendance'] as List<dynamic>? ?? const []))
            if (a is Map) (a['attendance_id'] as String): LiveAttendance.fromJson(_map(a)),
        },
        activities: {
          for (final a in (d['activities'] as List<dynamic>? ?? const []))
            if (a is Map) (a['activity_id'] as String): LiveActivity.fromJson(_map(a)),
        },
        feedback: d['feedback'] is Map ? LiveFeedback.fromJson(_map(d['feedback'])) : const LiveFeedback(),
        pulse: d['pulse'] is Map ? LivePulse.fromJson(_map(d['pulse'])) : const LivePulse(),
        qa: d['qa'] is Map ? LiveQa.fromJson(_map(d['qa'])) : const LiveQa(),
      );
    case 'attendance.opened' when attId != null:
      return s.copyWith(
        attendance: att((m) => m[attId] = LiveAttendance.fromJson(d, phase: 'open')),
        settledRevision: s.settledRevision + 1,
      );
    case 'attendance.updated' when attId != null:
      final cur = s.attendance[attId];
      final changed = _map(d['changed']);
      return s.copyWith(
        attendance: cur == null ? null : att((m) => m[attId] = cur.copyWith(counts: _counts(d['counts']))),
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
    case 'activity.opened' when actId != null:
      final opened = LiveActivity.fromJson({...d, 'opened_at': e.ts}, phase: 'open');
      return s.copyWith(
        activities: act((m) => m[actId] = opened),
        settledRevision: s.settledRevision + 1,
        lastActivityChange: ActivityChange(
          activityId: actId,
          opened: true,
          title: opened.title,
          kind: opened.kind,
          serial: (s.lastActivityChange?.serial ?? 0) + 1,
        ),
        settled: s.settled.containsKey(actId) ? ({...s.settled}..remove(actId)) : null,
      );
    case 'activity.updated' when actId != null:
      final cur = s.activities[actId];
      if (cur == null) return s;
      // SDD §22.32.3: a student's copy of an exam carries their window, and reads `closed` / `time_up` once their time
      // is over while others still write. Other activities keep their phase from the open / close events.
      final mine = d['my_window'] is Map ? _map(d['my_window']) : null;
      final timeUp = cur.isExam && d['ended_reason'] == 'time_up' && d['phase'] is String;
      return s.copyWith(
        activities: act(
          (m) => m[actId] = cur.copyWith(
            phase: timeUp ? d['phase'] as String : null,
            endedReason: timeUp ? 'time_up' : null,
            endsAt: _intOrNull(d['ends_at']),
            allowRevise: d['allow_revise'] as bool?,
            revealed: d['revealed'] as bool?,
            showNames: d['show_names'] as bool?,
            items: d['items'] is List ? [for (final i in d['items'] as List<dynamic>) _map(i)] : null,
            sebLocked: d['items'] is List ? d['seb_locked'] == true : null,
            myWindowState: mine?['state'] as String?,
            myEndsAt: _intOrNull(d['my_ends_at']),
            clearMyEndsAt: mine != null && d['my_ends_at'] == null,
            // SDD §22.49: a full state (it has `allow_revise`) says whether confidence is on; starting the discussion
            // drops the question's countdown.
            confidence: d.containsKey('allow_revise') ? d['confidence'] == true : null,
            reason: d.containsKey('allow_revise') ? d['reason'] == true : null,
            discussionEndsAt: LiveActivity._discussionEnd(d),
            held: d.containsKey('allow_revise') ? d['held'] == true : null,
            clearEndsAt: (d['two_round'] is Map || d['held'] == true) && d['ends_at'] == null,
            myCorrect: LiveActivity._marks(d['my_correct']),
          ),
        ),
      );
    case 'activity.closed' when actId != null:
      final cur = s.activities[actId];
      return cur == null ? s : s.copyWith(activities: act((m) => m[actId] = cur.copyWith(phase: 'closing')));
    case 'activity.settled' when actId != null:
      final cur = s.activities[actId];
      final items = d['items'] is List ? [for (final i in d['items'] as List<dynamic>) _map(i)] : null;
      final last = cur?.copyWith(
        phase: 'closed',
        revealed: d['revealed'] as bool?,
        items: items,
        sebLocked: items != null ? d['seb_locked'] == true : null,
        stats: d['stats'] is Map ? _map(d['stats']) : null,
        myCorrect: LiveActivity._marks(d['my_correct']),
      );
      return s.copyWith(
        activities: act((m) => m.remove(actId)),
        settledRevision: s.settledRevision + 1,
        lastActivityChange: ActivityChange(
          activityId: actId,
          opened: false,
          title: cur?.title,
          kind: cur?.kind,
          serial: (s.lastActivityChange?.serial ?? 0) + 1,
        ),
        settled: last == null ? null : _keepNewest({...s.settled}..remove(actId), actId, last),
      );
    case 'activity.reset' when actId != null:
      final cur = s.activities[actId];
      return cur == null
          ? s
          : s.copyWith(
              activities: act(
                (m) => m[actId] = cur.copyWith(runNo: _int(d['run_no'], cur.runNo), mine: const {}, clearStats: true, submissionRev: 0),
              ),
            );
    case 'stats.update' when actId != null:
      final cur = s.activities[actId];
      // After reveal staff get the de-identified student copy right after their own: keep theirs.
      final staffCopy = cur?.stats != null && cur!.stats!['audience'] == null && cur.stats!['run_no'] == d['run_no'];
      return cur == null || (d['audience'] == 'students' && staffCopy)
          ? s
          : s.copyWith(
              activities: act((m) => m[actId] = cur.copyWith(stats: d, answeredCount: _intOrNull(d['answered_count']))),
            );
    case 'answer.accepted' when actId != null:
      final cur = s.activities[actId];
      return cur == null
          ? s
          : s.copyWith(
              activities: act(
                (m) => m[actId] = cur.copyWith(
                  mine: {...cur.mine, '${d['item_id']}': _int(d['rev'])},
                  // Nobody answers during the discussion, so an answer after it is the second vote.
                  revoted: cur.discussionEndsAt != null ? true : null,
                ),
              ),
            );
    case 'submission.accepted' when actId != null:
      final cur = s.activities[actId];
      return cur == null
          ? s
          : s.copyWith(activities: act((m) => m[actId] = cur.copyWith(submissionRev: _int(d['rev'], cur.submissionRev + 1))));
    // M5-F05: groups open for rating (all), and a review sent from my other device (key only).
    case 'peer.targets' when actId != null:
      final cur = s.activities[actId];
      return cur == null
          ? s
          : s.copyWith(
              activities: act((m) => m[actId] = cur.copyWith(peer: {...?cur.peer, 'targets': d['targets'], 'group_ids': d['group_ids']})),
            );
    case 'peer.reviewed' when actId != null:
      final cur = s.activities[actId];
      final reviewed = [for (final k in (cur?.peer?['reviewed'] as List<dynamic>? ?? const [])) '$k'];
      final key = d['target_key'] as String?;
      return cur == null || key == null || reviewed.contains(key)
          ? s
          : s.copyWith(
              activities: act(
                (m) => m[actId] = cur.copyWith(
                  peer: {
                    ...?cur.peer,
                    'reviewed': [...reviewed, key],
                  },
                ),
              ),
            );
    case 'exam.submitted' when actId != null:
      final cur = s.activities[actId];
      return cur == null || _int(d['run_no'], cur.runNo) != cur.runNo
          ? s
          : s.copyWith(activities: act((m) => m[actId] = cur.copyWith(submittedCount: _int(d['submitted_count']))));
    // T-EXAM-14: a window changed or a make-up began (staff: anyone's; a student: their own). Pages re-read.
    case 'exam.window' when actId != null && d['user_id'] is String:
      final prev = s.examWindows[actId];
      final sig = ExamWindowSignal(
        userId: d['user_id'] as String,
        runNo: _int(d['run_no'], 1),
        state: d['state'] as String?,
        myEndsAt: _intOrNull(d['my_ends_at']),
        serial: (prev?.serial ?? 0) + 1,
      );
      // A student's own copy of the exam (only theirs carries a window): open again, or over for them.
      final cur = s.activities[actId];
      final mineNow = cur != null && cur.myWindowState != null && sig.state != null;
      final writing = const {'class', 'extended', 'makeup'}.contains(sig.state);
      return s.copyWith(
        examWindows: {...s.examWindows, actId: sig},
        activities: mineNow
            ? act(
                (m) => m[actId] = cur.copyWith(
                  myWindowState: sig.state,
                  myEndsAt: sig.myEndsAt,
                  clearMyEndsAt: sig.myEndsAt == null,
                  phase: writing ? 'open' : (cur.phase == 'open' ? 'closed' : null),
                  endedReason: writing || cur.phase != 'open' ? null : 'time_up',
                  clearEndedReason: writing,
                ),
              )
            : null,
      );
    case 'draw.result':
      return s.copyWith(
        lastDraw: LiveDraw(data: Map<String, dynamic>.of(d), serial: (s.lastDraw?.serial ?? 0) + 1),
      );
    // Class feedback (SDD §22.18): switched on / off or a new round; a new round clears every choice.
    case 'feedback.state':
      final f = s.feedback;
      final open = d['open'] == true;
      final round = _int(d['round'], f.round);
      final sameRound = open && f.open && round == f.round;
      final reopened = open && !f.open;
      return s.copyWith(
        feedback: LiveFeedback(
          open: open,
          openedAt: _intOrNull(d['opened_at']),
          round: round,
          counts: sameRound ? f.counts : const {},
          responders: sameRound ? f.responders : 0,
          trend: open && !reopened ? f.trend : const [],
          mine: sameRound ? f.mine : null,
          mineExpiresAt: sameRound ? f.mineExpiresAt : null,
        ),
      );
    case 'feedback.update':
      final f = s.feedback;
      final point = d['point'] is Map ? FeedbackPoint.fromJson(_map(d['point'])) : null;
      final trend = [
        for (final p in f.trend)
          if (point == null || p.at != point.at) p,
        ?point,
      ]..sort((a, b) => a.at.compareTo(b.at));
      return s.copyWith(
        feedback: LiveFeedback(
          open: f.open,
          openedAt: f.openedAt,
          round: _int(d['round'], f.round),
          counts: _counts(d['counts']),
          responders: _int(d['responders']),
          trend: trend,
        ),
      );
    case 'feedback.mine':
      final f = s.feedback;
      if (_int(d['round'], -1) != f.round) return s;
      final mine = _map(d['mine']);
      return s.copyWith(feedback: f.withMine(mine['choice'] as String?, _intOrNull(mine['expires_at'])));
    // The 30-second pulse (SDD §22.57): started (with its end) or over.
    case 'pulse.state':
      final p = s.pulse;
      final round = _int(d['round'], p.round);
      final same = round == p.round;
      return s.copyWith(
        pulse: LivePulse(
          round: round,
          endsAt: _intOrNull(d['ends_at']),
          responders: same ? p.responders : 0,
          answered: same && p.answered,
          results: p.results,
        ),
      );
    case 'pulse.update':
      return _int(d['round'], -1) == s.pulse.round ? s.copyWith(pulse: s.pulse.copyWith(responders: _int(d['responders']))) : s;
    case 'pulse.result':
      return s.copyWith(pulse: LivePulse.fromJson(d));
    // Q&A wall (SDD §22.21). `cleared`: the list went with it.
    case 'qa.state':
      final open = d['open'] == true;
      return s.copyWith(
        qa: LiveQa(open: open, openedAt: _intOrNull(d['opened_at']), questions: d['cleared'] == true ? const {} : s.qa.questions),
      );
    case 'qa.question' when d['id'] is String:
      return s.copyWith(qa: s.qa.upsert(QaQuestion.fromJson(d)));
    case 'qa.removed' when d['id'] is String:
      return s.copyWith(qa: s.qa.without(d['id'] as String));
    case 'qa.mine' when d['id'] is String:
      final q = s.qa.questions[d['id']];
      return q == null ? s : s.copyWith(qa: s.qa.withQuestions({...s.qa.questions, q.id: q.copyWith(mine: true)}));
    case 'qa.voted' when d['id'] is String:
      final q = s.qa.questions[d['id']];
      return q == null ? s : s.copyWith(qa: s.qa.withQuestions({...s.qa.questions, q.id: q.copyWith(voted: d['voted'] == true)}));
    case 'qa.votes':
      final next = {...s.qa.questions};
      for (final v in (d['votes'] as List<dynamic>? ?? const [])) {
        if (v is! Map) continue;
        final q = next[v['id']];
        if (q != null) next[q.id] = q.copyWith(votes: _int(v['votes'], q.votes));
      }
      return s.copyWith(qa: s.qa.withQuestions(next));
    case 'roster.changed':
      return s.copyWith(rosterRevision: s.rosterRevision + 1);
    // Exam proctoring (SDD §22.28): a stored event, and the live "off the paper right now" signal.
    case 'monitor.event' when actId != null && d['event'] is Map:
      final m = s.monitor[actId] ?? const LiveMonitor();
      final ev = MonitorEvent.fromJson(_map(d['event']));
      final away = ev.kind == 'leave' ? ({...m.away}..remove(ev.userId)) : m.away;
      return s.copyWith(
        monitor: {
          ...s.monitor,
          actId: LiveMonitor(rev: m.rev + 1, latest: ev, away: away),
        },
      );
    case 'monitor.away' when actId != null && d['user_id'] is String:
      final m = s.monitor[actId] ?? const LiveMonitor();
      final uid = d['user_id'] as String;
      final away = d['away'] == true ? {...m.away, uid: d['display_name'] as String? ?? ''} : ({...m.away}..remove(uid));
      return s.copyWith(
        monitor: {
          ...s.monitor,
          actId: LiveMonitor(rev: m.rev, latest: m.latest, away: away),
        },
      );
    default:
      return s;
  }
}
