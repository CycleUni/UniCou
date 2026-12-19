import 'dart:async';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show KeepAliveLink;
import 'package:material_ui/material_ui.dart';

import '../../features/courses/courses_repository.dart' show courseProvider;
import '../activity/activity_monitor.dart';
import '../config/env.dart';
import '../network/api_base.dart';
import '../network/api_client.dart';
import '../network/providers.dart';
import '../platform/capabilities.dart';
import '../platform/device_id.dart';
import '../time/clock.dart';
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
  Timer? _background;
  late ActivityMonitor _activity;
  AppLifecycleListener? _lifecycle;

  ApiClient get _api => ref.read(apiClientProvider);

  @override
  LiveState build() {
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
    final socket = _socket = LiveSocket(
      uri: liveSocketUri(Env.apiBase, Uri.base, courseId),
      connector: ref.watch(liveConnectorProvider),
      fetchProtocols: _fetchProtocols,
      helloExtra: () => {'client': _clientName(), 'app_version': '1.0.0', 'device_id': ref.read(deviceIdProvider)},
      canRetry: () => activity.active.value,
    );
    final sub = socket.events.listen(_apply);
    socket.status.addListener(_syncStatus);
    socket.degraded.addListener(_onDegraded);
    activity.active.addListener(_onActivity);
    _lifecycle = AppLifecycleListener(onStateChange: _onLifecycle);
    ref.onDispose(() {
      linger?.cancel();
      pool.remove(keep);
      unawaited(sub.cancel());
      activity.active.removeListener(_onActivity);
      _poll?.cancel();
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

  /// A pulse response (start, end or the student's own answer), folded in at once (SDD §22.57).
  void recordPulse(LivePulse p) => state = state.copyWith(pulse: p);

  /// The Q&A wall from a switch / clear response (SDD §22.21), folded in at once.
  void recordQa(LiveQa qa) => state = state.copyWith(qa: qa);

  /// A question from the viewer's own action (ask, vote, moderate): its own flags win over a push.
  void recordQaQuestion(QaQuestion q) => state = state.copyWith(qa: state.qa.withQuestions({...state.qa.questions, q.id: q}));

  void recordQaRemoved(String id) => state = state.copyWith(qa: state.qa.without(id));

  void _apply(LiveEnvelope e) => state = reduceLive(state, e).copyWith(offsetMs: _socket.clockOffsetMs);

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
      state = state.copyWith(attendance: const {}, activities: const {});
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

  /// Polls only while degraded, the budget lasts and someone is using the app (see [ActivityMonitor]): a
  /// background tab or an untouched one has nobody to show a snapshot to, and catches up with one poll on
  /// return. Once the budget is spent the state is `stalled` and only [retry] starts again.
  void _syncPoll() {
    _poll?.cancel();
    _poll = null;
    if (!_socket.degraded.value || !_activity.active.value || _spent) return;
    unawaited(_pollAndSchedule());
  }

  bool get _spent => _polls > livePollDelays.length && !_questionOpen;

  /// A question that can still be answered: the student must hear when it changes or ends.
  bool get _questionOpen => state.activities.values.any((a) => a.isOpen && (a.endsAt == null || state.serverNow() <= a.endsAt!));

  Future<void> _pollAndSchedule() async {
    _polls++;
    await pollOnce();
    if (!_socket.degraded.value) return;
    if (_spent) {
      state = state.copyWith(stalled: true);
      return;
    }
    if (state.stalled) state = state.copyWith(stalled: false);
    _poll?.cancel();
    _poll = Timer(livePollDelays[math.min(_polls, livePollDelays.length) - 1], () {
      _poll = null;
      if (_activity.active.value) unawaited(_pollAndSchedule());
    });
  }

  /// The banner's retry button: a fresh budget for both the socket and the polls.
  void retry() {
    _polls = 0;
    state = state.copyWith(stalled: false);
    _socket.retryNow();
    _syncPoll();
  }

  /// `GET /courses/{cid}/live` folded in as a snapshot (the WS fallback, and a manual refresh).
  Future<void> pollOnce() async {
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

  /// Staff console / projector view (decides whether projector-only pushes are sent).
  void setView(String mode) => _socket.setView(mode);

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
