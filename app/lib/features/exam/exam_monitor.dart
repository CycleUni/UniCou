import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../../core/errors/app_error.dart';
import '../../core/realtime/live_state.dart' show MonitorEvent;
import '../activities/activity_models.dart' show MyExamWindow;
import 'monitor_device.dart';

export '../../core/realtime/live_state.dart' show MonitorEvent;

int _int(Object? v) => v is num ? v.toInt() : 0;

/// One device type that opened a paper (T-EXAM-12): client plus OS / browser families.
class MonitorDeviceInfo {
  const MonitorDeviceInfo({this.client, this.os, this.browser});

  factory MonitorDeviceInfo.fromJson(Map<String, dynamic> j) =>
      MonitorDeviceInfo(client: j['client'] as String?, os: j['os'] as String?, browser: j['browser'] as String?);

  final String? client;
  final String? os;
  final String? browser;

  /// "Web · Windows · Chrome", "iOS App".
  String get label => monitorDeviceLabel(client: client, os: os, browser: browser);
}

/// Where a student's paper is (SDD §22.30): `not_entered` (no paper), `in_progress`, `submitted`.
enum PaperState { notEntered, inProgress, submitted }

/// One student of the class on the proctoring dashboard (T-EXAM-09 / T-EXAM-12; SDD §22.28 / §22.30).
class MonitorStudent {
  const MonitorStudent({
    required this.userId,
    required this.displayName,
    this.seatNo,
    this.studentNo,
    this.state = PaperState.notEntered,
    this.awaySince,
    this.devices = const [],
    this.leaveCount = 0,
    this.suspiciousCount = 0,
    this.awayMs = 0,
    this.deviceCount = 0,
    this.lastEventAt,
    this.removed = false,
    this.window,
    this.capped = false,
  });

  factory MonitorStudent.fromJson(Map<String, dynamic> j) => MonitorStudent(
    userId: j['user_id'] as String? ?? '',
    displayName: j['display_name'] as String? ?? '',
    seatNo: (j['seat_no'] as num?)?.toInt(),
    studentNo: j['student_no'] as String?,
    state: switch (j['state']) {
      'in_progress' => PaperState.inProgress,
      'submitted' => PaperState.submitted,
      _ => PaperState.notEntered,
    },
    awaySince: (j['away_since'] as num?)?.toInt(),
    devices: [
      for (final d in (j['devices'] as List<dynamic>? ?? const []))
        if (d is Map) MonitorDeviceInfo.fromJson(Map<String, dynamic>.from(d)),
    ],
    leaveCount: _int(j['leave_count']),
    suspiciousCount: _int(j['suspicious_count']),
    awayMs: _int(j['away_ms']),
    deviceCount: _int(j['device_count']),
    lastEventAt: (j['last_event_at'] as num?)?.toInt(),
    removed: j['removed'] == true,
    window: j['window'] is Map ? MyExamWindow.fromJson(Map<String, dynamic>.from(j['window'] as Map)) : null,
    capped: j['capped'] == true,
  );

  /// T-EXAM-14: the student's individual window now (null = none).
  final MyExamWindow? window;

  /// The run's event cap (500) is reached: later events are not stored.
  final bool capped;

  /// Writing in a make-up right now.
  bool get inMakeup => window?.state == 'makeup';

  final String userId;
  final String displayName;
  final int? seatNo;
  final String? studentNo;
  final PaperState state;

  /// Off the paper right now since (server time), as of the last read; null otherwise.
  final int? awaySince;
  final List<MonitorDeviceInfo> devices;
  final int leaveCount;

  /// Suspicious events: leaves over the threshold and multi-device openings.
  final int suspiciousCount;
  final int awayMs;
  final int deviceCount;
  final int? lastEventAt;

  /// No longer an active student of the course (still listed: has a paper or events in this run).
  final bool removed;

  bool get multiDevice => deviceCount > 1;

  /// Distinct device types, in the order they opened the paper.
  String get deviceLabel => {for (final d in devices) d.label}.join('、');
}

/// The dashboard counts (SDD §22.30).
class MonitorSummary {
  const MonitorSummary({
    this.roster = 0,
    this.notEntered = 0,
    this.entered = 0,
    this.submitted = 0,
    this.suspicious = 0,
    this.windowsActive = 0,
    this.windowsPending = 0,
  });

  factory MonitorSummary.fromJson(Map<String, dynamic> j) {
    final w = j['windows'] is Map ? Map<String, dynamic>.from(j['windows'] as Map) : const <String, dynamic>{};
    return MonitorSummary(
      roster: _int(j['roster']),
      notEntered: _int(j['not_entered']),
      entered: _int(j['entered']),
      submitted: _int(j['submitted']),
      suspicious: _int(j['suspicious']),
      windowsActive: _int(w['active']),
      windowsPending: _int(w['pending']),
    );
  }

  /// T-EXAM-14: students writing on extra time or in a make-up now, and make-ups still to begin.
  final int windowsActive;
  final int windowsPending;

  /// 應考人數: active students of the course.
  final int roster;

  /// 未進入試題: no paper.
  final int notEntered;

  /// 已檢視題目: opened the paper (handed-in papers included).
  final int entered;

  /// 已送出.
  final int submitted;

  /// 可疑動態數.
  final int suspicious;
}

/// `GET /activities/{aid}/monitor`: whether proctoring is on, the counts, the current run's feed (newest
/// first) and one row per student.
class MonitorView {
  const MonitorView({
    required this.status,
    required this.suspiciousAfterMs,
    required this.students,
    required this.events,
    this.enabled = true,
    this.summary = const MonitorSummary(),
    this.truncated = false,
  });

  factory MonitorView.fromJson(Map<String, dynamic> j) => MonitorView(
    status: j['status'] as String? ?? 'open',
    enabled: j['enabled'] != false,
    suspiciousAfterMs: (j['suspicious_after_ms'] as num?)?.toInt() ?? 5000,
    summary: j['summary'] is Map ? MonitorSummary.fromJson(Map<String, dynamic>.from(j['summary'] as Map)) : const MonitorSummary(),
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

  /// T-EXAM-11: proctoring on for this exam.
  final bool enabled;
  final int suspiciousAfterMs;
  final MonitorSummary summary;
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

  static String ackKeyOf(String activityId) => 'uc_exam_monitor_ack_$activityId';

  /// T-EXAM-11: the student accepted the proctoring notice for this paper (`<user id>:<run>`), kept over a reload.
  Future<bool> acknowledged(String activityId, String userId, int runNo) async {
    try {
      return (await SharedPreferences.getInstance()).getString(ackKeyOf(activityId)) == '$userId:$runNo';
    } on Object {
      return false;
    }
  }

  Future<void> acknowledge(String activityId, String userId, int runNo) async {
    try {
      await (await SharedPreferences.getInstance()).setString(ackKeyOf(activityId), '$userId:$runNo');
    } on Object {
      // Best effort: the notice shows again after a reload.
    }
  }
}

final examMonitorStoreProvider = Provider<ExamMonitorStore>((ref) => const ExamMonitorStore());

/// Client name sent with the events (`web` / `ios` / `android`).
String monitorClientName() => monitorDeviceType().client;

/// Retry delays while the server cannot be reached (weak network); the backlog is kept meanwhile.
const examMonitorRetryDelays = [Duration(seconds: 2), Duration(seconds: 5), Duration(seconds: 15), Duration(seconds: 30)];

/// Retries of what is still queued once reporting stopped (handed in, page left).
const examMonitorRetriesAfterStop = 3;

/// S-EXAM-03 離開畫面偵測回報: while a paper is being answered, notices it leaving the screen — the App
/// going to the background or another app in front (paused / hidden), a hidden browser tab, a blurred browser
/// window (inactive, Web only: on a phone `inactive` is a notification shade or a system sheet over the App and
/// does not count, SDD §22.32.5) — and reports, when the student is back, one `leave` with the device's start and end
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
    MonitorDeviceType? device,
    int Function()? clock,
    bool listen = true,
    this.isWeb,
  }) : device = device ?? monitorDeviceType(),
       _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch) {
    if (listen) _lifecycle = AppLifecycleListener(onStateChange: onLifecycle);
  }

  final String activityId;
  final String userId;
  final int runNo;
  final String deviceId;

  /// Client and OS / browser families (T-EXAM-12); never the user agent.
  final MonitorDeviceType device;

  /// Web: a blurred window (`inactive`) counts as away; in the App only `paused` / `hidden` / `detached` do. By default
  /// the Web is the device whose client is `web`.
  bool get web => isWeb ?? device.client == 'web';
  final bool? isWeb;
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

  /// Retries left for what is still queued after [stop] (the last leave before a hand-in on a weak network).
  int _afterStop = examMonitorRetriesAfterStop;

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

  /// Body fields every request carries: this device and its type.
  Map<String, Object?> get _device => {'device_id': deviceId, 'client': device.client, 'os': device.os, 'browser': ?device.browser};

  /// No more reporting (handed in, time up, the exam closed, page left). What is queued is still sent, with
  /// a few retries ([examMonitorRetriesAfterStop]) while the exam is still open.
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

  /// Stops; a pending retry of what is still queued keeps running (bounded) and then ends by itself.
  void dispose() => stop();

  /// Drops everything, retries included (tests, sign-out).
  void cancel() {
    stop();
    _retry?.cancel();
    _retry = null;
    _afterStop = 0;
  }

  /// `resumed` is the paper on screen; everything else is away — `inactive` only on the Web (a blurred window), never
  /// in the App (SDD §22.32.5: a pulled-down notification shade or a system dialog is not leaving).
  void onLifecycle(AppLifecycleState s) {
    if (_stopped || !_started) return;
    if (s == AppLifecycleState.inactive && !web) return;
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
          ..._device,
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
        await send({..._device, 'events': batch});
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
      } else {
        _scheduleRetry();
      }
    } on Object {
      _scheduleRetry();
    } finally {
      _sending = false;
    }
  }

  void _scheduleRetry() {
    if (_stopped) {
      // After a hand-in the paper is still open for a while: a few more tries, then the backlog stays stored.
      if (_afterStop <= 0) return;
      _afterStop--;
    }
    final d = examMonitorRetryDelays[_attempt.clamp(0, examMonitorRetryDelays.length - 1)];
    _attempt++;
    _retry?.cancel();
    final force = _stopped;
    _retry = Timer(d, () => unawaited(flush(force: force)));
  }
}
