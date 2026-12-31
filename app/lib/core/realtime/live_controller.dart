import 'dart:async';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show KeepAliveLink;
import 'package:material_ui/material_ui.dart';

import '../../features/activities/activities_repository.dart' show activitiesRepositoryProvider;
import '../../features/attendance/attendance_repository.dart' show attendanceRepositoryProvider;
import '../../features/courses/courses_repository.dart' show courseProvider;
import '../activity/activity_monitor.dart';
import '../auth/auth_state.dart';
import '../config/env.dart';
import '../network/api_base.dart';
import '../network/api_client.dart';
import '../network/providers.dart';
import '../network/retry_policy.dart';
import '../platform/capabilities.dart';
import '../platform/device_id.dart';
import '../time/clock.dart';
import 'home_relay.dart';
import 'live_connection.dart';
import 'live_socket.dart';
import 'live_state.dart';

export '../activity/activity_monitor.dart' show connectivityChangesProvider;

/// How sockets are opened; tests swap in a fake.
final liveConnectorProvider = Provider<LiveConnector>((ref) => connectWebSocket);

/// Polls while the socket is degraded (SDD §10.8), each wait longer than the last; after the last one it stops
/// and the banner offers a retry button instead of refreshing on a fixed beat forever — except while a question
/// is open, when it goes on at the last wait (SDD §22.47).
const livePollDelays = [Duration(seconds: 5), Duration(seconds: 15), Duration(seconds: 30), Duration(seconds: 60)];

/// How long a stopped activity may stay settling before its list row shows a settlement failure
/// with a retry.
/// Settlement normally lands in seconds (submit grace plus the flush); the server only reports
/// `flush_failed` after minutes of flush retries, which is too long to leave a teacher guessing.
/// The retry re-sends the close (idempotent once closed) after one snapshot poll, and a settlement
/// that still lands afterwards clears the failed row on its own.
const settleTimeout = Duration(seconds: 60);

/// Native apps drop the socket after this long in the background (SDD §16.7).
const liveBackgroundGrace = Duration(seconds: 30);

/// A course's channel stays open this long after its last page closes, so going back to the course (or hopping
/// between two) reuses the socket and resumes nothing: no ticket, no dial, no snapshot. One person may hold up to
/// five sockets per course (LIVE_CONN_PER_USER, per course), so lingering ones never push out another course's.
const liveLinger = Duration(minutes: 2);

/// At most this many course channels linger at once (those no page watches); the one that has lingered longest
/// closes first, so a device never holds more than the open course(s) plus this many sockets.
const liveLingerMax = 2;

/// The lingering course channels of one app, oldest first.
class LingerPool {
  final _entries = <KeepAliveLink>[];

  void add(KeepAliveLink link) {
    _entries.add(link);
    while (_entries.length > liveLingerMax) {
      _entries.removeAt(0).close();
    }
  }

  void remove(KeepAliveLink link) => _entries.remove(link);
}

final lingerPoolProvider = Provider<LingerPool>((ref) => LingerPool());

/// What every student of a class hears at the same moment (a question settles, the key is revealed, an activity
/// opens) and then reads over REST waits a random 0..[liveFetchSpread] first, so a class of 1000 reaches the API
/// over a few seconds instead of in one. Staff pages read at once: there are few of them.
const liveFetchSpread = Duration(seconds: 3);

final _spreadRandom = math.Random();

/// Course details whose brought-along socket ticket was used (each opens one socket).
final _usedTickets = Expando<bool>();

/// The wait before such a read; tests set it to zero (flutter_test_config.dart), so the read happens at once.
@visibleForTesting
Duration Function() liveFetchDelay = () => Duration(milliseconds: _spreadRandom.nextInt(liveFetchSpread.inMilliseconds + 1));

/// Runs [read] after [liveFetchDelay], or at once when that is zero. [read] checks itself whether its page is
/// still there.
void spreadFetch(void Function() read) {
  final wait = liveFetchDelay();
  if (wait == Duration.zero) {
    read();
  } else {
    Timer(wait, read);
  }
}

String _clientName() => PlatformCapabilities.current().clientName;

/// The latest course whose live channel ended because it was archived (`course.archived` + close 4010),
/// with a serial so the same course archived twice still notifies. The course shell reloads the course.
class CourseArchivedLive extends Notifier<({String courseId, int serial})?> {
  @override
  ({String courseId, int serial})? build() => null;

  void signal(String courseId) => state = (courseId: courseId, serial: (state?.serial ?? 0) + 1);
}

final courseArchivedLiveProvider = NotifierProvider<CourseArchivedLive, ({String courseId, int serial})?>(CourseArchivedLive.new);

/// Live state of one course, kept while a course page watches it and for [liveLinger] after.
final liveProvider = NotifierProvider.autoDispose.family<LiveController, LiveState, String>(LiveController.new);

class LiveController extends Notifier<LiveState> {
  LiveController(this.courseId);

  final String courseId;

  late LiveSocket _socket;
  Timer? _poll;

  /// One [settleTimeout] timer per pending settlement, from when this device first saw it pending.
  final _settleTimers = <String, Timer>{};
  Timer? _background;
  late ActivityMonitor _activity;
  AppLifecycleListener? _lifecycle;

  ApiClient get _api => ref.read(apiClientProvider);

  @override
  LiveState build() {
    // A different account (or sign-out) must never inherit the previous user's socket.
    ref.watch(authStateProvider.select((a) => a is SignedIn ? a.userId : null));
    // Linger: the last page leaving starts the clock, a page coming back stops it.
    final keep = ref.keepAlive();
    final pool = ref.read(lingerPoolProvider);
    Timer? linger;
    ref.onCancel(() {
      pool.add(keep);
      linger = Timer(liveLinger, keep.close);
    });
    ref.onResume(() {
      linger?.cancel();
      linger = null;
      pool.remove(keep);
    });
    final activity = _activity = ref.watch(activityMonitorProvider);
    final relay = ref.read(homeRelayProvider);
    final socket = _socket = LiveSocket(
      uri: liveSocketUri(Env.apiBase, Uri.base, courseId),
      connector: ref.watch(liveConnectorProvider),
      fetchProtocols: _fetchProtocols,
      helloExtra: () => {
        'client': _clientName(),
        'app_version': '1.0.0',
        'device_id': ref.read(liveClientIdProvider),
        'home': relay.alone.value,
      },
      canRetry: () => activity.active.value,
    );
    if (_projectors > 0) _view();
    final sub = socket.events.listen((e) => e.type == 'home.changed' ? relay.add(e) : _apply(e));
    void onAlone() => socket.setHome(relay.alone.value);
    relay.alone.addListener(onAlone);
    socket.status.addListener(_syncStatus);
    socket.degraded.addListener(_onDegraded);
    activity.active.addListener(_onActivity);
    _lifecycle = AppLifecycleListener(onStateChange: _onLifecycle);
    ref.onDispose(() {
      linger?.cancel();
      pool.remove(keep);
      unawaited(sub.cancel());
      relay.alone.removeListener(onAlone);
      activity.active.removeListener(_onActivity);
      _poll?.cancel();
      for (final t in _settleTimers.values) {
        t.cancel();
      }
      _settleTimers.clear();
      _background?.cancel();
      _lifecycle?.dispose();
      socket.status.removeListener(_syncStatus);
      socket.degraded.removeListener(_onDegraded);
      unawaited(socket.dispose());
    });
    // Start after build returns so listeners see the initial state first.
    scheduleMicrotask(socket.start);
    return const LiveState(status: LiveStatus.connecting);
  }

  Future<List<String>> _fetchProtocols() async {
    final opened = await _openedTicket();
    if (opened != null) return opened;
    return apiCall(() async {
      final res = await _api.dio.post<Map<String, dynamic>>('/courses/$courseId/live/ticket', data: const <String, Object?>{});
      return (res.data!['protocols'] as List<dynamic>).cast<String>();
    });
  }

  /// The ticket the course read brought as the course page opened (courseProvider), while unused and fresh. The first
  /// connect waits for that read (started at the same moment) rather than asking for a ticket of its own.
  Future<List<String>?> _openedTicket() async {
    try {
      // Only a course already being read: a socket alone never starts a read of the course.
      // ignore: deprecated_member_use
      if (!ref.exists(courseProvider(courseId))) return null;
      final detail = await ref.read(courseProvider(courseId).future).timeout(const Duration(seconds: 10));
      final ticket = detail.liveTicket;
      if (ticket == null || _usedTickets[detail] == true || !ref.mounted) return null;
      if (!ticket.freshAt(ref.read(clockProvider)().millisecondsSinceEpoch)) return null;
      _usedTickets[detail] = true;
      return ticket.protocols;
    } on Object {
      return null;
    }
  }

  /// The student's own check-in succeeded: no event carries it back, so fold it in here (the course
  /// "attendance" dot and the Live prompt go away at once).
  void recordMyCheckIn(String attendanceId, MyCheckIn mine) {
    final cur = state.attendance[attendanceId];
    if (cur == null) return;
    state = state.copyWith(
      attendance: {
        ...state.attendance,
        attendanceId: cur.copyWith(mine: mine),
      },
    );
  }

  /// An exam that shows no question after the hand-in: this device keeps none of them either.
  void dropExamItems(String activityId) {
    final live = state.activities[activityId], done = state.settled[activityId];
    if ((live?.items ?? const []).isEmpty && (done?.items ?? const []).isEmpty) return;
    state = state.copyWith(
      activities: live == null ? null : {...state.activities, activityId: live.copyWith(items: const [])},
      settled: done == null ? null : {...state.settled, activityId: done.copyWith(items: const [])},
    );
  }

  /// A feedback response (switch, reset or the student's own tap) folded in at once (SDD §22.18); the
  /// pushed events say the same thing a moment later.
  void recordFeedback(LiveFeedback f) {
    final cur = state.feedback;
    state = state.copyWith(
      feedback: LiveFeedback(
        open: f.open,
        openedAt: f.openedAt,
        round: f.round,
        counts: f.counts.isEmpty && f.round == cur.round ? cur.counts : f.counts,
        responders: f.counts.isEmpty && f.round == cur.round ? cur.responders : f.responders,
        trend: f.trend.isEmpty && f.round == cur.round ? cur.trend : f.trend,
        mine: f.mine,
        mineExpiresAt: f.mineExpiresAt,
      ),
    );
  }

  /// Exact feedback state for an optimistic switch flip / rollback (no count-preserving merge:
  /// turning on or resetting really does clear the shares on screen at once).
  void replaceFeedback(LiveFeedback f) => state = state.copyWith(feedback: f);

  /// A pulse response (start, end or the student's own answer), folded in at once (SDD §22.57).
  void recordPulse(LivePulse p) => state = state.copyWith(pulse: p);

  /// The Q&A wall from a switch / clear response (SDD §22.21), folded in at once.
  void recordQa(LiveQa qa) => state = state.copyWith(qa: qa);

  /// A question from the viewer's own action (ask, vote, moderate): its own flags win over a push.
  void recordQaQuestion(QaQuestion q) => state = state.copyWith(qa: state.qa.withQuestions({...state.qa.questions, q.id: q}));

  void recordQaRemoved(String id) => state = state.copyWith(qa: state.qa.without(id));

  /// A sheet this device just created, folded in from the create response at once: the console
  /// shows the live panel without waiting for `attendance.opened` or a snapshot poll (both then
  /// confirm the same sheet; counts arrive with them).
  void recordAttendanceOpened({
    required String id,
    required String mode,
    String title = '',
    int openedAt = 0,
    int onTimeUntil = 0,
    int closesAt = 0,
    bool codeRequired = false,
  }) {
    if (state.attendance[id]?.isOpen == true) return;
    state = state.copyWith(
      attendance: {
        ...state.attendance,
        id: LiveAttendance(
          id: id,
          phase: 'open',
          mode: mode,
          title: title,
          openedAt: openedAt,
          onTimeUntil: onTimeUntil,
          closesAt: closesAt,
          codeRequired: codeRequired,
        ),
      },
      settlements: state.settlementFor('attendance', id) == null
          ? null
          : ({...state.settlements}..remove(EntitySettlement.settlementKey('attendance', id))),
    );
  }

  void _apply(LiveEnvelope e) {
    state = reduceLive(state, e).copyWith(offsetMs: _socket.clockOffsetMs);
    _syncSettleTimers();
  }

  /// The close call of each tracked settlement, kept so its failed row's retry re-sends the same
  /// close (an exam's `force` included) instead of a reconstructed one. Keyed like settlements.
  final _closeCalls = <String, Future<Map<String, dynamic>> Function()>{};

  /// The shared non-blocking stop for every stoppable entity (question, exam, peer review, slide /
  /// remote question — all kind `activity` — and attendance): synchronously register a pending
  /// settlement (with the [title] snapshot) and flip the live copy to `closing`, so the caller can
  /// leave the console / unlock its controls in the same frame; then send [closeCall] in the
  /// background and branch on the response phase. `*.settled` — or the degraded poll's snapshot —
  /// clears the pending row when the results are in; a failed close marks it as a settlement
  /// failure, with the error and a retry, never silently; [settleTimeout] does the same if nothing lands in time.
  /// Any pre-check that decides *how* to close (an exam's extension holders, a confirm dialog)
  /// belongs to the caller, before this marking. Returns whether it actually stopped (false when
  /// the close failed, the flush already failed, or an exam's class period ended while extensions
  /// run), for the caller's undo toast. Callers must not await this before navigating / unlocking.
  Future<bool> stopEntity({
    required String kind,
    required String id,
    String title = '',
    required Future<Map<String, dynamic>> Function() closeCall,
  }) {
    final key = EntitySettlement.settlementKey(kind, id);
    _closeCalls[key] = closeCall;
    _markSettlement(
      EntitySettlement(
        startedAtMs: DateTime.now().millisecondsSinceEpoch,
        kind: kind,
        id: id,
        title: title.isNotEmpty ? title : _liveTitle(kind, id),
        inFlight: true,
      ),
      flipToClosing: true,
    );
    return _close(kind, id);
  }

  /// Stops an activity (question / exam / peer / slide / remote) without blocking on settlement.
  Future<bool> stopActivity(String activityId, {String title = '', bool force = false}) => stopEntity(
    kind: 'activity',
    id: activityId,
    title: title,
    closeCall: () => ref.read(activitiesRepositoryProvider).close(activityId, force: force),
  );

  /// Stops an attendance sheet without blocking on settlement.
  Future<bool> stopAttendance(String attendanceId, {String title = ''}) => stopEntity(
    kind: 'attendance',
    id: attendanceId,
    title: title,
    closeCall: () => ref.read(attendanceRepositoryProvider).close(attendanceId),
  );

  String _liveTitle(String kind, String id) =>
      kind == 'attendance' ? (state.attendance[id]?.title ?? '') : (state.activities[id]?.title ?? '');

  /// The default close for a settlement this device did not stop itself (seen closing, or after a
  /// reload): the plain close of its kind. An exam stopped with `force` keeps that only while its
  /// original [stopEntity] call is remembered above.
  Future<Map<String, dynamic>> Function() _defaultCloseCall(String kind, String id) => kind == 'attendance'
      ? () => ref.read(attendanceRepositoryProvider).close(id)
      : () => ref.read(activitiesRepositoryProvider).close(id);

  /// The failed row's retry: one snapshot first (the settlement may have landed while the socket
  /// was down, which clears the row), then the close again — idempotent once closed, and the
  /// server's flush retry path while `flush_failed`.
  Future<bool> retrySettlement(String id, {String kind = 'activity', String title = ''}) async {
    final key = EntitySettlement.settlementKey(kind, id);
    _closeCalls.putIfAbsent(key, () => _defaultCloseCall(kind, id));
    // Mark pending synchronously first (the failed row flips to settling in the same frame); the
    // snapshot poll after it cannot clear an in-flight entry, and the close below answers
    // `closed` when there is nothing left to settle (settled while away, REST-only failed row).
    final prev = state.settlementFor(kind, id);
    _markSettlement(
      EntitySettlement(
        startedAtMs: DateTime.now().millisecondsSinceEpoch,
        kind: kind,
        id: id,
        title: title.isNotEmpty ? title : (prev?.title ?? _liveTitle(kind, id)),
        inFlight: true,
      ),
      flipToClosing: true,
    );
    await pollOnce();
    if (!ref.mounted) return false;
    return _close(kind, id);
  }

  Future<bool> _close(String kind, String id) async {
    final key = EntitySettlement.settlementKey(kind, id);
    try {
      final r = await (_closeCalls[key] ?? _defaultCloseCall(kind, id))();
      if (!ref.mounted) return false;
      final phase = r['status'] as String? ?? r['phase'] as String?;
      if (phase == 'closed') {
        // Already settled (or settled inside the request): clear the row and let lists re-read.
        _clearSettlement(kind, id, bumpRevision: true);
        return true;
      }
      if (phase == 'flush_failed') {
        final cur =
            state.settlementFor(kind, id) ?? EntitySettlement(startedAtMs: DateTime.now().millisecondsSinceEpoch, kind: kind, id: id);
        _markSettlement(cur.copyWith(failed: true, clearError: true, inFlight: false));
        return false;
      }
      if (phase == 'open') {
        // An exam whose class period ended while extensions run: not settling at all. The live
        // copy goes back to open so its console (extensions still writing) is reachable again.
        _clearSettlement(kind, id);
        _flipPhase(kind, id, 'open');
        return false;
      }
      // closing / flushing (or no phase reported): pending until `*.settled` or the poll snapshot
      // clears it. The degraded poll must keep running for it even if the socket is down.
      final cur = state.settlementFor(kind, id);
      if (cur != null) _markSettlement(cur.copyWith(inFlight: false));
      _syncPoll();
      return true;
    } on Object catch (e) {
      if (!ref.mounted) return false;
      if (e is AppError && e.code.endsWith('errSettling')) {
        // Already settling on the server (`live.errSettling` / `attendance.errSettling`): stay
        // pending and catch up with one snapshot.
        final cur = state.settlementFor(kind, id);
        if (cur != null) _markSettlement(cur.copyWith(failed: false, clearError: true, inFlight: false));
        unawaited(pollOnce());
        _syncPoll();
        return true;
      }
      final cur = state.settlementFor(kind, id) ?? EntitySettlement(startedAtMs: DateTime.now().millisecondsSinceEpoch, kind: kind, id: id);
      _markSettlement(cur.copyWith(failed: true, error: e, inFlight: false));
      return false;
    }
  }

  /// Flips the live copy's phase in place (the optimistic `closing`, or back to `open` above).
  void _flipPhase(String kind, String id, String phase) {
    if (kind == 'attendance') {
      final cur = state.attendance[id];
      if (cur != null && cur.phase != phase) {
        state = state.copyWith(
          attendance: {
            ...state.attendance,
            id: cur.copyWith(phase: phase),
          },
        );
      }
    } else {
      final cur = state.activities[id];
      if (cur != null && cur.phase != phase) {
        state = state.copyWith(
          activities: {
            ...state.activities,
            id: cur.copyWith(phase: phase),
          },
        );
      }
    }
  }

  void _markSettlement(EntitySettlement s, {bool flipToClosing = false}) {
    state = state.copyWith(settlements: {...state.settlements, s.key: s});
    if (flipToClosing) _flipPhase(s.kind, s.id, 'closing');
    _syncSettleTimers();
  }

  void _clearSettlement(String kind, String id, {bool bumpRevision = false}) {
    final key = EntitySettlement.settlementKey(kind, id);
    _closeCalls.remove(key);
    if (!state.settlements.containsKey(key) && !bumpRevision) return;
    state = state.copyWith(
      settlements: {...state.settlements}..remove(key),
      settledRevision: bumpRevision ? state.settledRevision + 1 : null,
      closedRevision: bumpRevision ? state.closedRevision + 1 : null,
    );
    _syncSettleTimers();
  }

  /// Arms one timeout per pending settlement and drops timers for settled / failed rows. On
  /// timeout, one snapshot poll first: if the settlement landed while the socket was down the
  /// snapshot clears the row; only a row still pending after that shows a settlement failure with
  /// a retry.
  void _syncSettleTimers() {
    for (final id in _settleTimers.keys.toList()) {
      final s = state.settlements[id];
      if (s == null || s.failed) _settleTimers.remove(id)?.cancel();
    }
    for (final e in state.settlements.entries) {
      if (e.value.failed || _settleTimers.containsKey(e.key)) continue;
      final id = e.key;
      _settleTimers[id] = Timer(settleTimeout, () async {
        _settleTimers.remove(id);
        if (!ref.mounted) return;
        await pollOnce();
        if (!ref.mounted) return;
        final cur = state.settlements[id];
        if (cur != null && !cur.failed) {
          _markSettlement(cur.copyWith(failed: true, error: const SettlementTimeout(), inFlight: false));
        }
      });
    }
  }

  /// The socket has been open at least once (see [LiveState.reconnectRevision]).
  bool _openedOnce = false;

  void _syncStatus() {
    final stop = _socket.stopReason;
    final archivedNow = stop == LiveStop.courseArchived && state.stop != LiveStop.courseArchived;
    final status = _socket.status.value;
    final reopened = status == LiveStatus.open && _openedOnce;
    if (status == LiveStatus.open) _openedOnce = true;
    state = state.copyWith(status: status, stop: stop, reconnectRevision: reopened ? state.reconnectRevision + 1 : null);
    if (archivedNow) {
      // Archiving closed every open sheet and activity on the server; no closing events follow.
      state = state.copyWith(attendance: const {}, attendanceChanges: const {}, activities: const {}, settlements: const {});
      _closeCalls.clear();
      _syncSettleTimers();
      ref.read(courseArchivedLiveProvider.notifier).signal(courseId);
    }
  }

  void _onDegraded() {
    if (!_socket.degraded.value) _polls = 0; // back online: a later drop starts a fresh budget
    state = state.copyWith(degraded: _socket.degraded.value, stalled: _socket.degraded.value && state.stalled);
    _syncPoll();
  }

  /// Polls made since the connection went down (see [livePollDelays]).
  int _polls = 0;

  /// A degraded poll request is in flight (see [_pollAndSchedule]).
  bool _polling = false;

  /// Polls only while degraded, the budget lasts and someone is using the app (see [ActivityMonitor]): a
  /// background tab or an untouched one has nobody to show a snapshot to, and catches up with one poll on
  /// return. Once the budget is spent the state is `stalled` and only [retry] starts again.
  void _syncPoll({bool force = false}) {
    if (!_socket.degraded.value || !_activity.active.value || _spent) {
      _poll?.cancel();
      _poll = null;
      return;
    }
    // A poll already scheduled or in flight is the next snapshot; syncing again (a settlement
    // closing, activity returning) must not cancel its wait and poll at once, or repeated syncs
    // poll far more often than [livePollDelays] and burn the budget early. [force] (the banner's
    // retry) still cuts a pending wait short, but never doubles an in-flight poll.
    if (_polling || (_poll != null && !force)) return;
    _poll?.cancel();
    _poll = null;
    unawaited(_pollAndSchedule());
  }

  bool get _spent => _polls > livePollDelays.length && !_liveWorkPending;

  /// Work the poll must keep hearing about: a question that can still be answered (the student must
  /// hear when it changes or ends), an open or settling attendance sheet, or any entity still
  /// settling — without this a socket drop during settling would spend the poll budget and leave
  /// the row spinning until the timeout. The snapshot then clears the pending row (settled while
  /// the socket was down).
  bool get _liveWorkPending =>
      state.activities.values.any((a) => (a.isOpen && (a.endsAt == null || state.serverNow() <= a.endsAt!)) || a.isSettling) ||
      state.attendance.values.any((a) => a.isOpen || a.isSettling) ||
      state.hasPendingSettlement;

  Future<void> _pollAndSchedule() async {
    _polling = true;
    _polls++;
    try {
      await pollOnce();
    } finally {
      _polling = false;
    }
    if (!_socket.degraded.value) return;
    if (_spent) {
      state = state.copyWith(stalled: true);
      return;
    }
    if (state.stalled) state = state.copyWith(stalled: false);
    _poll?.cancel();
    // [_polls] can be back at 0 here (a retry or a brief recovery reset it while this poll was in
    // flight); the first wait is the floor, never an index below it.
    _poll = Timer(withJitter(livePollDelays[math.max(1, math.min(_polls, livePollDelays.length)) - 1]), () {
      _poll = null;
      if (_activity.active.value) unawaited(_pollAndSchedule());
    });
  }

  /// The banner's retry button: a fresh budget for both the socket and the polls.
  void retry() {
    _polls = 0;
    state = state.copyWith(stalled: false);
    _socket.retryNow();
    _syncPoll(force: true);
  }

  /// The snapshot request in flight, if any; overlapping [pollOnce] callers share it.
  Future<void>? _pollInFlight;

  /// `GET /courses/{cid}/live` folded in as a snapshot (the WS fallback, and a manual refresh).
  /// Callers that overlap (the degraded poll, a settlement timeout, a manual refresh) share one
  /// request instead of each asking for the same snapshot at the same moment.
  Future<void> pollOnce() {
    final inFlight = _pollInFlight;
    if (inFlight != null) return inFlight;
    final future = _pollOnce();
    _pollInFlight = future;
    return future.whenComplete(() {
      if (identical(_pollInFlight, future)) _pollInFlight = null;
    });
  }

  Future<void> _pollOnce() async {
    try {
      final res = await _api.dio.get<Map<String, dynamic>>('/courses/$courseId/live');
      final data = res.data ?? const {};
      final serverNow = data['server_now'];
      if (serverNow is int) _socket.observeServerTime(serverNow);
      _apply(LiveEnvelope(type: 'snapshot', seq: 0, ts: 0, data: data));
    } on DioException {
      // Keep the last known state; the banner already says the connection is down.
    }
  }

  /// Every message of the socket, for what [LiveState] does not keep (the projector cursor, SDD §22.51.1).
  Stream<LiveEnvelope> get events => _socket.events;

  /// The projector pages open for this course. One may replace another, and the console below them may be built anew
  /// (a window dragged across a breakpoint) while they are up: it is the console's view only once the last is gone.
  int _projectors = 0;

  /// A staff console is shown (decides, with the two below, whether projector-only pushes are sent).
  void showConsole() => _view();

  void enterProjector() {
    _projectors++;
    _view();
  }

  void leaveProjector() {
    _projectors--;
    _view();
  }

  void _view() => _socket.setView(_projectors > 0 ? 'projector' : 'console');

  /// Back (shown, online, input after idle): redial what was held back, poll if degraded. Away: stop polling.
  void _onActivity() {
    if (_activity.active.value) _socket.resume();
    _syncPoll();
  }

  /// Native only: drop the socket after [liveBackgroundGrace] in the background; [_onActivity] redials.
  void _onLifecycle(AppLifecycleState s) {
    switch (s) {
      case AppLifecycleState.resumed:
        _background?.cancel();
        _background = null;
      case AppLifecycleState.paused || AppLifecycleState.hidden:
        if (PlatformCapabilities.current().keepsSocketInBackground) return; // a background tab keeps its socket
        _background ??= Timer(liveBackgroundGrace, () {
          _background = null;
          _socket.suspend();
        });
      default:
    }
  }
}
