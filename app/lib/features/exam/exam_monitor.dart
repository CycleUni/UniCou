import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../../core/errors/app_error.dart';
import '../../core/realtime/live_state.dart' show MonitorEvent;

export '../../core/realtime/live_state.dart' show MonitorEvent;

int _int(Object? v) => v is num ? v.toInt() : 0;

/// One student's proctoring totals (T-EXAM-09; SDD §22.28).
class MonitorStudent {
  const MonitorStudent({
    required this.userId,
    required this.displayName,
    this.seatNo,
    this.studentNo,
    this.leaveCount = 0,
    this.suspiciousCount = 0,
    this.awayMs = 0,
    this.deviceCount = 0,
    this.lastEventAt,
  });

  factory MonitorStudent.fromJson(Map<String, dynamic> j) => MonitorStudent(
    userId: j['user_id'] as String? ?? '',
    displayName: j['display_name'] as String? ?? '',
    seatNo: (j['seat_no'] as num?)?.toInt(),
    studentNo: j['student_no'] as String?,
    leaveCount: _int(j['leave_count']),
    suspiciousCount: _int(j['suspicious_count']),
    awayMs: _int(j['away_ms']),
    deviceCount: _int(j['device_count']),
    lastEventAt: (j['last_event_at'] as num?)?.toInt(),
  );

  final String userId;
  final String displayName;
  final int? seatNo;
  final String? studentNo;
  final int leaveCount;
  final int suspiciousCount;
  final int awayMs;
  final int deviceCount;
  final int? lastEventAt;

  bool get multiDevice => deviceCount > 1;
}

/// `GET /activities/{aid}/monitor`: the current run's feed (newest first) and per-student totals.
class MonitorView {
  const MonitorView({
    required this.status,
    required this.suspiciousAfterMs,
    required this.students,
    required this.events,
    this.truncated = false,
  });

  factory MonitorView.fromJson(Map<String, dynamic> j) => MonitorView(
    status: j['status'] as String? ?? 'open',
    suspiciousAfterMs: (j['suspicious_after_ms'] as num?)?.toInt() ?? 5000,
    students: [
      for (final s in (j['students'] as List<dynamic>? ?? const []))
        if (s is Map) MonitorStudent.fromJson(Map<String, dynamic>.from(s)),
    ],
    events: [
      for (final e in (j['events'] as List<dynamic>? ?? const []))
        if (e is Map) MonitorEvent.fromJson(Map<String, dynamic>.from(e)),
    ],
    truncated: j['truncated'] == true,
  );

  final String status;
  final int suspiciousAfterMs;
  final List<MonitorStudent> students;
  final List<MonitorEvent> events;
  final bool truncated;

  int get suspiciousTotal => students.fold(0, (n, s) => n + s.suspiciousCount);
}

/// What the device still owes the server for one paper, kept over a reload or a killed app (Web
/// `localStorage`): events not yet accepted, and when the paper left the screen if it has not come back.
class MonitorBacklog {
  const MonitorBacklog({required this.userId, required this.runNo, this.events = const [], this.leftAt});

  factory MonitorBacklog.fromJson(Map<String, dynamic> j) => MonitorBacklog(
    userId: j['user'] as String? ?? '',
    runNo: (j['run'] as num?)?.toInt() ?? 0,
    leftAt: (j['left_at'] as num?)?.toInt(),
    events: [
      for (final e in (j['events'] as List<dynamic>? ?? const []))
        if (e is Map) Map<String, Object?>.from(e),
    ],
  );

  final String userId;
  final int runNo;
  final List<Map<String, Object?>> events;
  final int? leftAt;

  Map<String, Object?> toJson() => {'user': userId, 'run': runNo, 'left_at': leftAt, 'events': events};
}

/// Plain storage of [MonitorBacklog]s, keyed by activity id (never the secure store).
class ExamMonitorStore {
  const ExamMonitorStore();

  static String keyOf(String activityId) => 'uc_exam_monitor_$activityId';

  Future<MonitorBacklog?> load(String activityId) async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(keyOf(activityId));
      return raw == null ? null : MonitorBacklog.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } on Object {
      return null;
    }
  }

  Future<void> save(String activityId, MonitorBacklog b) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (b.events.isEmpty && b.leftAt == null) {
        await prefs.remove(keyOf(activityId));
      } else {
        await prefs.setString(keyOf(activityId), jsonEncode(b.toJson()));
      }
    } on Object {
      // Best effort: reporting goes on from memory.
    }
  }
}

final examMonitorStoreProvider = Provider<ExamMonitorStore>((ref) => const ExamMonitorStore());

/// Client name sent with the events (`web` / `ios` / `android`).
String monitorClientName() => kIsWeb ? 'web' : (defaultTargetPlatform == TargetPlatform.iOS ? 'ios' : 'android');

/// Retry delays while the server cannot be reached (weak network); the backlog is kept meanwhile.
const examMonitorRetryDelays = [Duration(seconds: 2), Duration(seconds: 5), Duration(seconds: 15), Duration(seconds: 30)];

/// S-EXAM-03 離開畫面偵測回報: while a paper is being answered, notices it leaving the screen — the App
/// going to the background or another app in front (paused / hidden), a hidden browser tab, a blurred browser
/// window (inactive) — and reports, when the student is back, one `leave` with the device's start and end
/// time. The moment it leaves, a best-effort `away` goes out so staff see it live. On start it reports
/// `open` with this device's id, which the server turns into a multi-device event on a second device.
///
/// Weak network: events are queued (persisted per paper) and sent in batches when the server is reachable
/// again; the server keeps its own receive time, so late events are still in order of arrival and ids make
/// a resent batch count once. A killed App or reloaded page that left the paper finishes the leave on the
/// next start. Once the exam is no longer open (409) the backlog is dropped. Nothing is reported after
/// [stop] (handed in, time up, exam closed).
class ExamMonitorReporter {
  ExamMonitorReporter({
    required this.activityId,
    required this.userId,
    required this.runNo,
    required this.deviceId,
    required this.send,
    this.store = const ExamMonitorStore(),
    String? client,
    int Function()? clock,
    bool listen = true,
  }) : client = client ?? monitorClientName(),
       _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch) {
    if (listen) _lifecycle = AppLifecycleListener(onStateChange: onLifecycle);
  }

  final String activityId;
  final String userId;
  final int runNo;
  final String deviceId;
  final String client;
  final ExamMonitorStore store;

  /// POST /activities/{aid}/monitor-events with this body; throws [AppError].
  final Future<void> Function(Map<String, Object?> body) send;
  final int Function() _clock;

  AppLifecycleListener? _lifecycle;
  final List<Map<String, Object?>> _queue = [];
  int? _leftAt;
  bool _started = false;
  bool _stopped = false;
  bool _sending = false;
  int _attempt = 0;
  Timer? _retry;

  static const _uuid = Uuid();

  /// Events not yet accepted by the server (tests and diagnostics).
  List<Map<String, Object?>> get pending => List.unmodifiable(_queue);

  bool get away => _leftAt != null;

  MonitorBacklog get _backlog => MonitorBacklog(userId: userId, runNo: runNo, events: List.of(_queue), leftAt: _leftAt);

  Future<void> start() async {
    if (_started || _stopped) return;
    _started = true;
    final saved = await store.load(activityId);
    if (_stopped) return;
    if (saved != null && saved.userId == userId && saved.runNo == runNo) {
      _queue.addAll(saved.events);
      // Left the paper and never came back on this device before (killed App, closed tab): finish it now.
      final left = saved.leftAt;
      if (left != null) _queue.add(_leave(left, _clock()));
    }
    _queue.add({'id': _uuid.v4(), 'kind': 'open', 'at': _clock()});
    await _persist();
    await flush();
  }

  /// No more reporting (handed in, time up, the exam closed, page left). What is queued is still sent once.
  void stop() {
    if (_stopped) return;
    _stopped = true;
    _lifecycle?.dispose();
    _lifecycle = null;
    if (_leftAt != null) {
      _queue.add(_leave(_leftAt!, _clock()));
      _leftAt = null;
    }
    unawaited(_persist());
    unawaited(flush(force: true));
  }

  void dispose() {
    stop();
    _retry?.cancel();
    _retry = null;
  }

  /// `resumed` is the paper on screen; everything else (inactive = a blurred window too) is away.
  void onLifecycle(AppLifecycleState s) {
    if (_stopped || !_started) return;
    if (s == AppLifecycleState.resumed) {
      final left = _leftAt;
      if (left == null) return;
      _leftAt = null;
      _queue.add(_leave(left, _clock()));
      unawaited(_persist());
      unawaited(flush());
    } else if (_leftAt == null) {
      _leftAt = _clock();
      unawaited(_persist());
      // Live signal only: not queued, never retried.
      unawaited(
        send({
          'device_id': deviceId,
          'client': client,
          'events': [
            {'id': _uuid.v4(), 'kind': 'away', 'at': _leftAt},
          ],
        }).catchError((Object _) {}),
      );
    }
  }

  /// Connectivity came back: send what is owed now instead of waiting for the next retry.
  void onOnline() {
    _attempt = 0;
    unawaited(flush());
  }

  Map<String, Object?> _leave(int left, int back) => {
    'id': _uuid.v4(),
    'kind': 'leave',
    'left_at': left,
    'returned_at': back < left ? left : back,
  };

  Future<void> _persist() => store.save(activityId, _backlog);

  /// Sends the queue in batches of 50; keeps it on network / 5xx / 429 and retries with back-off.
  Future<void> flush({bool force = false}) async {
    if (_sending || _queue.isEmpty || (_stopped && !force)) return;
    _sending = true;
    _retry?.cancel();
    _retry = null;
    try {
      while (_queue.isNotEmpty) {
        final batch = _queue.take(50).toList();
        await send({'device_id': deviceId, 'client': client, 'events': batch});
        _queue.removeRange(0, batch.length);
        _attempt = 0;
        await _persist();
      }
    } on AppError catch (e) {
      final transient = e.isUnavailable || e.code == 'client.errNetwork' || (e.status ?? 0) >= 500 || e.status == 429;
      if (!transient) {
        // Closed, not an exam, removed from the course: nothing more will be taken.
        _queue.clear();
        _leftAt = null;
        _stopped = true;
        _lifecycle?.dispose();
        _lifecycle = null;
        await _persist();
      } else if (!_stopped) {
        _scheduleRetry();
      }
    } on Object {
      if (!_stopped) _scheduleRetry();
    } finally {
      _sending = false;
    }
  }

  void _scheduleRetry() {
    final d = examMonitorRetryDelays[_attempt.clamp(0, examMonitorRetryDelays.length - 1)];
    _attempt++;
    _retry?.cancel();
    _retry = Timer(d, () => unawaited(flush()));
  }
}
