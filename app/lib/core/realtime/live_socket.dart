import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../errors/app_error.dart';
import 'live_connection.dart';

/// One server message (SDD §9.4): `{v, type, seq, ts, data}`, and `replay: true` on a stored event sent again.
class LiveEnvelope {
  const LiveEnvelope({required this.type, required this.seq, required this.ts, this.replay = false, this.data = const {}});

  factory LiveEnvelope.fromJson(Map<String, dynamic> j) => LiveEnvelope(
    type: j['type'] as String? ?? '',
    seq: (j['seq'] as num?)?.toInt() ?? 0,
    ts: (j['ts'] as num?)?.toInt() ?? 0,
    replay: j['replay'] == true,
    data: j['data'] is Map ? Map<String, dynamic>.from(j['data'] as Map) : const {},
  );

  final String type;

  /// Course-wide sequence; 0 for connection-local messages (`error`).
  final int seq;

  /// Server time (ms) — used for the clock offset (C-SYS-03), unless [replay].
  final int ts;

  /// A stored event sent again after a reconnect: [ts] is when it happened, not now.
  final bool replay;
  final Map<String, dynamic> data;
}

enum LiveStatus { idle, connecting, open, reconnecting, closed }

/// Why the socket stopped (no reconnect by itself); [replaced] alone dials again once the page is used.
///
/// [courseGone] is close 4010 after `course.deleted`; [courseArchived] is the same close code after
/// `course.archived` (the course still exists, read-only).
enum LiveStop { none, normal, forbidden, courseGone, courseArchived, replaced }

/// Close codes (SDD §9.4).
abstract final class LiveClose {
  static const normal = 1000;
  static const expired = 4001;
  static const forbidden = 4003;
  static const rate = 4008;
  static const replaced = 4009;
  static const courseGone = 4010;
}

/// Reconnect delay: 0.5 s doubling to 30 s with full jitter (SDD §10.8): a random point between 0.25 s and the
/// doubling ceiling, so clients that failed together do not retry together. [attempt] starts at 1.
Duration backoffDelay(int attempt, Random random) {
  final ceiling = min(30000, 2000 * pow(2, max(0, attempt - 1)).toInt());
  return Duration(milliseconds: max(1000, (ceiling * random.nextDouble()).round()));
}

/// The first redial after an open socket drops waits a random 0..[dropSpread]. A deploy or a restarted object
/// drops every socket of a class at the same moment; spread over this window their tickets, dials and replays
/// reach the API over a few seconds instead of in a fraction of one. Later attempts follow [backoffDelay].
const dropSpread = Duration(seconds: 5);

/// An expired connection (4001) is redialled at once, but only while it did not just expire the same way:
/// a 4001 within this long of the previous one counts as a failure (backoff, [LiveSocket.degraded]).
const expiredLoopWindow = Duration(seconds: 30);

/// Course live channel (SDD §10.8, §16.7): ticket → `unicou.v1` + `ticket.<jwt>` subprotocols →
/// `hello{last_seq}` → replay or snapshot. Reconnects with backoff, honours the close codes, tracks the
/// server clock offset, and reports [degraded] after 3 consecutive failures so callers can poll.
///
/// Every dial costs a ticket request, so redialing follows UniBooks' chat sockets: a retry only goes out
/// while [canRetry] (someone is using the app: shown, online, not idle); one that comes due otherwise,
/// or the one after [maxAttempts] failures in a row, is *owed* instead and made by [resume]. An open
/// socket is never closed for being idle.
///
/// Sequence gaps: `seq` is course-wide but events are filtered per audience (students never get staff
/// events, nobody gets another user's `answer.accepted`), so gaps are normal on a healthy socket and are
/// not treated as loss — a TCP stream does not drop frames. Missed events are recovered by resuming with
/// `last_seq` on every reconnect; duplicates (`seq ≤ last_seq`) are dropped.
class LiveSocket {
  LiveSocket({
    required this.uri,
    required this.fetchProtocols,
    required this.connector,
    Map<String, Object?> Function()? helloExtra,
    Random? random,
    int Function()? nowMs,
    bool Function()? canRetry,
  }) : _canRetry = canRetry ?? (() => true),
       _helloExtra = helloExtra ?? (() => const {}),
       _random = random ?? Random(),
       _now = nowMs ?? (() => DateTime.now().millisecondsSinceEpoch);

  final Uri uri;

  /// `POST /courses/{cid}/live/ticket` → the `protocols` array. Throws AppError.
  final Future<List<String>> Function() fetchProtocols;
  final LiveConnector connector;
  final Map<String, Object?> Function() _helloExtra;
  final Random _random;
  final int Function() _now;
  final bool Function() _canRetry;

  /// Failures in a row after which the socket stops redialing until [resume] (UniBooks
  /// `MAX_RECONNECT_ATTEMPTS`): a broken server is otherwise dialed every 30 s for as long as it lasts.
  static const maxAttempts = 8;

  final _events = StreamController<LiveEnvelope>.broadcast();
  final status = ValueNotifier<LiveStatus>(LiveStatus.idle);
  final degraded = ValueNotifier<bool>(false);
  LiveStop stopReason = LiveStop.none;

  /// Last course-wide seq applied; null until the first snapshot or event.
  int? lastSeq;

  Stream<LiveEnvelope> get events => _events.stream;

  final _offsets = <int>[];
  int _failures = 0;
  int _generation = 0;
  int? _handled;
  Timer? _retry;
  LiveConnection? _conn;
  StreamSubscription<Object?>? _sub;
  bool _stopped = false;

  /// The socket that just ended had been open (see [dropSpread]).
  bool _wasOpen = false;

  /// When the last 4001 came (null = none lately); a second one within [expiredLoopWindow] is a failure.
  int? _lastExpiredAt;

  /// A reconnect was held back (nobody using the app, or [maxAttempts] reached); [resume] makes it.
  bool _owed = false;
  bool get reconnectOwed => _owed;
  String? _view;

  /// `course.archived` was pushed: the 4010 close that follows means archived, not deleted.
  bool _archived = false;

  /// Median of (server ts − local now) over recent messages.
  int get clockOffsetMs {
    if (_offsets.isEmpty) return 0;
    final sorted = [..._offsets]..sort();
    return sorted[sorted.length ~/ 2];
  }

  int get failures => _failures;

  /// Feed a server time seen elsewhere (e.g. the polling snapshot's `server_now`).
  void observeServerTime(int serverMs) {
    _offsets.add(serverMs - _now());
    if (_offsets.length > 9) _offsets.removeAt(0);
  }

  void start() {
    if (_stopped || status.value == LiveStatus.open || status.value == LiveStatus.connecting) return;
    _connect();
  }

  /// App resumed / network restored: retry now instead of waiting for the backoff timer.
  void reconnectNow() {
    if (_stopped || status.value == LiveStatus.open || status.value == LiveStatus.connecting) return;
    _retry?.cancel();
    _owed = false;
    _connect();
  }

  /// The visitor is back (shown, online, input after idle): dial now — the reconnect held back
  /// meanwhile gets a fresh attempt budget, a pending backoff is cut short. No-op while open.
  void resume() {
    if (_stopped) return;
    if (_owed) _failures = 0;
    reconnectNow();
  }

  /// Someone asked to try again (the banner's retry): a fresh attempt budget, dialled now.
  void retryNow() {
    if (_stopped) return;
    _failures = 0;
    reconnectNow();
  }

  /// Background on native (SDD §16.7): drop the socket but keep [lastSeq]; [reconnectNow] resumes.
  void suspend() {
    if (_stopped) return;
    _retry?.cancel();
    _generation++;
    _teardown(LiveClose.normal);
    _owed = true;
    status.value = LiveStatus.reconnecting;
  }

  /// Staff view mode (`console` / `projector`); re-sent after every reconnect, never twice on one connection (the
  /// server keeps it, and closes a connection that sends too much).
  void setView(String mode) {
    if (_view == mode) return;
    _view = mode;
    if (status.value == LiveStatus.open) _send('view', {'mode': mode});
  }

  /// Whether Home changes may come over this socket (`HomeRelay.alone`); after a reconnect the hello says it.
  void setHome(bool alone) {
    if (status.value == LiveStatus.open) _send('home', {'alone': alone});
  }

  Future<void> dispose() async {
    _stopped = true;
    _retry?.cancel();
    _generation++;
    _teardown(LiveClose.normal);
    if (stopReason == LiveStop.none) stopReason = LiveStop.normal;
    status.value = LiveStatus.closed;
    await _events.close();
  }

  Future<void> _connect() async {
    final gen = ++_generation;
    _wasOpen = false;
    stopReason = LiveStop.none;
    status.value = LiveStatus.connecting;
    final List<String> protocols;
    try {
      protocols = await fetchProtocols();
    } on AppError catch (e) {
      if (gen != _generation) return;
      if (e.status == 403 || e.status == 404) return _terminal(LiveStop.forbidden);
      return _lost(gen, null, atLeast: e.retryAfter);
    } on Object {
      if (gen != _generation) return;
      return _lost(gen, null);
    }
    if (gen != _generation || _stopped) return;
    final conn = connector(uri, protocols);
    _conn = conn;
    _sub = conn.stream.listen(_onMessage, onDone: () => _lost(gen, conn.closeCode), onError: (Object _) {}, cancelOnError: false);
    try {
      await conn.ready;
    } on Object {
      return _lost(gen, conn.closeCode);
    }
    if (gen != _generation || _stopped) return;
    _failures = 0;
    _wasOpen = true;
    degraded.value = false;
    status.value = LiveStatus.open;
    _send('hello', {'last_seq': lastSeq, ..._helloExtra()});
    final view = _view;
    if (view != null) _send('view', {'mode': view});
  }

  void _send(String type, Map<String, Object?> data) {
    try {
      _conn?.send(jsonEncode({'type': type, 'data': data}));
    } on Object {
      // A dead socket reports itself through onDone.
    }
  }

  void _onMessage(Object? raw) {
    final Map<String, dynamic> json;
    try {
      json = jsonDecode(raw is String ? raw : utf8.decode(raw! as List<int>)) as Map<String, dynamic>;
    } on Object {
      return;
    }
    final e = LiveEnvelope.fromJson(json);
    final last = lastSeq;
    final duplicate = e.type != 'snapshot' && e.seq > 0 && last != null && e.seq <= last;
    // An old event says when it happened, not what time it is; a server from before `replay` still sends duplicates.
    if (e.ts > 0 && !e.replay && !duplicate) observeServerTime(e.ts);
    if (e.type == 'course.archived') _archived = true;
    switch (e.type) {
      case 'resync':
        // Server asks for a fresh start: a hello without last_seq always yields a snapshot.
        lastSeq = null;
        _send('hello', {'last_seq': null, ..._helloExtra()});
        return;
      case 'snapshot':
        lastSeq = e.seq;
      default:
        if (duplicate) return;
        if (e.seq > 0) lastSeq = e.seq;
    }
    _events.add(e);
  }

  void _lost(int gen, int? code, {Duration? atLeast}) {
    if (gen != _generation || _handled == gen) return;
    _handled = gen;
    _teardown(null);
    final dropped = _wasOpen;
    _wasOpen = false;
    if (_stopped) return;
    switch (code) {
      // 1000 from the server is not an ending: the platform closes sockets that way when a Durable Object restarts or
      // a deploy rolls out. Only a close this side asked for ([dispose], which sets [_stopped] first) is terminal;
      // a server 1000 redials like any dropped socket (jittered over [dropSpread], so a class does not return at once).
      case LiveClose.forbidden:
        return _terminal(LiveStop.forbidden);
      case LiveClose.courseGone:
        return _terminal(_archived ? LiveStop.courseArchived : LiveStop.courseGone);
      case LiveClose.replaced:
        // The person has more pages open than the server keeps (their oldest is closed). Redialling by itself would push
        // out the next one in turn, so it waits until this page is used again ([resume]).
        stopReason = LiveStop.replaced;
        _owed = true;
        status.value = LiveStatus.closed;
        return;
      case LiveClose.expired:
        // Ticket / connection lifetime: a fresh ticket is fetched on every connect, so retry at once. Twice in a
        // row within [expiredLoopWindow] is not a lifetime ending but a loop (clock skew, a role that keeps
        // changing): from then on it counts as a failure and backs off.
        final nowMs = _now();
        final last = _lastExpiredAt;
        _lastExpiredAt = nowMs;
        if (last == null || nowMs - last > expiredLoopWindow.inMilliseconds) {
          status.value = LiveStatus.reconnecting;
          _retry = Timer(Duration.zero, _retryDue);
          return;
        }
    }
    _failures++;
    if (_failures >= 3) degraded.value = true;
    status.value = LiveStatus.reconnecting;
    if (_failures >= maxAttempts) {
      _owed = true;
      return;
    }
    var delay = dropped ? Duration(milliseconds: _random.nextInt(dropSpread.inMilliseconds + 1)) : backoffDelay(_failures, _random);
    if (code == LiveClose.rate && delay < const Duration(seconds: 10)) delay = const Duration(seconds: 10);
    // The ticket request was answered with a Retry-After.
    if (atLeast != null && delay < atLeast) delay = atLeast;
    _retry = Timer(delay, _retryDue);
  }

  /// A scheduled retry: dial only if someone is using the app, else owe it to [resume].
  void _retryDue() {
    _retry = null;
    if (_stopped) return;
    if (!_canRetry()) {
      _owed = true;
      return;
    }
    _connect();
  }

  void _terminal(LiveStop reason) {
    stopReason = reason;
    _stopped = true;
    _retry?.cancel();
    status.value = LiveStatus.closed;
  }

  void _teardown(int? code) {
    unawaited(_sub?.cancel());
    _sub = null;
    final conn = _conn;
    _conn = null;
    if (conn != null) unawaited(conn.close(code).catchError((Object _) {}));
  }
}
