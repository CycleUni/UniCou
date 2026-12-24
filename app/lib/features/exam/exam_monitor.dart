import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../core/errors/app_error.dart';
import '../../core/network/retry_policy.dart';
import '../../core/realtime/live_state.dart' show MonitorEvent;
import '../../core/storage/local_store.dart';
import '../../l10n/gen/app_localizations.dart';
import '../activities/activity_models.dart' show MyExamWindow;
import 'monitor_browser.dart';
import 'monitor_device.dart';
import 'monitor_signals.dart';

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

  /// "Web · Windows · Chrome", "iOS App", in the viewer's locale.
  String label(AppLocalizations l10n) => monitorDeviceLabel(l10n, client: client, os: os, browser: browser);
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

  /// Distinct device types, in the order they opened the paper, in the viewer's locale.
  String deviceLabel(AppLocalizations l10n) => {for (final d in devices) d.label(l10n)}.join(l10n.examMonitorDeviceListJoin);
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

  /// Expected examinees: active students of the course.
  final int roster;

  /// Not entered yet: no paper.
  final int notEntered;

  /// Viewed the questions: opened the paper (handed-in papers included).
  final int entered;

  /// Submitted.
  final int submitted;

  /// Suspicious events.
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
/// `localStorage`): events not yet accepted, when the paper left the screen if it has not come back (and whether
/// that began in UniCou's own picker), and the signals being folded ([MonitorSignal.name] → first time and count).
class MonitorBacklog {
  const MonitorBacklog({
    required this.userId,
    required this.runNo,
    this.events = const [],
    this.leftAt,
    this.leftInPicker = false,
    this.folded = const {},
  });

  factory MonitorBacklog.fromJson(Map<String, dynamic> j) => MonitorBacklog(
    userId: j['user'] as String? ?? '',
    runNo: (j['run'] as num?)?.toInt() ?? 0,
    leftAt: (j['left_at'] as num?)?.toInt(),
    leftInPicker: j['left_picker'] == true,
    events: [
      for (final e in (j['events'] as List<dynamic>? ?? const []))
        if (e is Map) Map<String, Object?>.from(e),
    ],
    folded: {
      for (final MapEntry(:key, :value) in (j['folded'] as Map? ?? const {}).entries)
        if (value case [final num at, final num count]) '$key': (at: at.toInt(), count: count.toInt()),
    },
  );

  final String userId;
  final int runNo;
  final List<Map<String, Object?>> events;
  final int? leftAt;
  final bool leftInPicker;
  final Map<String, ({int at, int count})> folded;

  Map<String, Object?> toJson() => {
    'user': userId,
    'run': runNo,
    'left_at': leftAt,
    if (leftInPicker) 'left_picker': true,
    'events': events,
    if (folded.isNotEmpty)
      'folded': {
        for (final MapEntry(:key, :value) in folded.entries) key: [value.at, value.count],
      },
  };
}

/// Plain storage of [MonitorBacklog]s, keyed by activity id (never the secure store).
class ExamMonitorStore {
  const ExamMonitorStore();

  static StoreKey keyOf(String activityId) => StoreKey.global('exam_monitor.$activityId', legacy: ['uc_exam_monitor_$activityId']);

  Future<MonitorBacklog?> load(String activityId) async {
    try {
      final raw = await const LocalStore().getString(keyOf(activityId));
      return raw == null ? null : MonitorBacklog.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } on Object {
      return null;
    }
  }

  Future<void> save(String activityId, MonitorBacklog b) async {
    try {
      const store = LocalStore();
      if (b.events.isEmpty && b.leftAt == null && b.folded.isEmpty) {
        await store.remove(keyOf(activityId));
      } else {
        await store.setString(keyOf(activityId), jsonEncode(b.toJson()));
      }
    } on Object {
      // Best effort: reporting goes on from memory.
    }
  }

  static StoreKey ackKeyOf(String activityId) =>
      StoreKey.global('exam_monitor_ack.$activityId', legacy: ['uc_exam_monitor_ack_$activityId']);

  /// T-EXAM-11: the student accepted the proctoring notice for this paper (`<user id>:<run>`), kept over a reload.
  Future<bool> acknowledged(String activityId, String userId, int runNo) async {
    try {
      return await const LocalStore().getString(ackKeyOf(activityId)) == '$userId:$runNo';
    } on Object {
      return false;
    }
  }

  Future<void> acknowledge(String activityId, String userId, int runNo) async {
    try {
      await const LocalStore().setString(ackKeyOf(activityId), '$userId:$runNo');
    } on Object {
      // Best effort: the notice shows again after a reload.
    }
  }
}

final examMonitorStoreProvider = Provider<ExamMonitorStore>((ref) => const ExamMonitorStore());

/// Client name sent with the events (`web` / `ios` / `android`).
String monitorClientName() => monitorDeviceType().client;

/// Retry delays while the server cannot be reached (weak network); the backlog is kept meanwhile.
const examMonitorRetryDelays = [
  Duration(seconds: 2),
  Duration(seconds: 5),
  Duration(seconds: 15),
  Duration(seconds: 30),
  Duration(seconds: 60),
];

/// Retries of what is still queued once reporting stopped (handed in, page left).
const examMonitorRetriesAfterStop = 3;

/// Repeats of one signal within this long (from the first) are one event with a count (SDD §22.28): at most one row
/// per kind per five minutes, and a request for them only when the five minutes are up (or the paper is handed in).
const examMonitorFoldWindow = Duration(minutes: 5);

/// The API's largest `count`.
const _maxCount = 1000;

/// S-EXAM-03 leave-screen detection report: while a paper is being answered, notices it leaving the screen — the App
/// going to the background or another app in front (paused / hidden), a hidden browser tab — and reports, when the
/// student is back, one `leave` with the device's start and end time. The moment it leaves, a best-effort `away` goes
/// out so staff see it live. On start it reports `open` with this device's id, which the server turns into a
/// multi-device event on a second device.
///
/// A blurred window that stays visible (inactive; Web and desktop apps) is a `blur` signal, never suspicious; one that is
/// then hidden is a leave from the moment it blurred. On a phone `inactive` is a notification shade or a system sheet
/// over it and does not count (SDD §22.32.5). While UniCou's own picker is open ([whileOwnPicker]: an answer upload's
/// camera, photos or file dialog) nothing is reported unless the paper stays off the screen (or the window blurred)
/// longer than [ownPickerAllowance]; then it is a leave marked `picker` with no live `away` (or a blur).
///
/// Other signals ([MonitorSignal]: the browser's clipboard and full screen, the App's split screen, screenshots and
/// recording) are folded per kind for [examMonitorFoldWindow] and sent as one event with a count, so a student writes
/// few rows however often they happen.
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
    Stream<MonitorSignal>? signals,
    this.isWeb,
  }) : device = device ?? monitorDeviceType(),
       _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch),
       _listen = listen,
       _signals = signals ?? (listen ? monitorSignals : null) {
    if (listen) _lifecycle = AppLifecycleListener(onStateChange: onLifecycle);
  }

  final String activityId;
  final String userId;
  final int runNo;
  final String deviceId;

  /// Client and OS / browser families (T-EXAM-12); never the user agent.
  final MonitorDeviceType device;

  /// The browser's own checks run (clipboard, full screen). By default the Web is the device whose client is `web`.
  bool get web => isWeb ?? device.client == 'web';

  /// `inactive` is a window that lost the focus: in a browser and in the desktop apps. On a phone it is a system sheet.
  bool get windowed => web || (device.client == 'other' && const {'macos', 'windows'}.contains(device.os));
  final bool? isWeb;
  final ExamMonitorStore store;

  /// POST /activities/{aid}/monitor-events with this body; throws [AppError].
  final Future<void> Function(Map<String, Object?> body) send;
  final int Function() _clock;

  final bool _listen;
  final Stream<MonitorSignal>? _signals;
  AppLifecycleListener? _lifecycle;
  StreamSubscription<MonitorSignal>? _signalSub;
  void Function()? _stopBrowser;
  final List<Map<String, Object?>> _queue = [];
  int? _leftAt;

  /// The current leave began while UniCou's own picker was open.
  bool _leftInPicker = false;

  /// [windowed]: the window lost focus at (while the page stayed visible), and whether UniCou's own picker was open then.
  int? _blurAt;
  bool _blurInPicker = false;

  /// Signals being folded: first time and count, by kind; sent when [_foldTimer] fires.
  final Map<MonitorSignal, ({int at, int count})> _folded = {};
  Timer? _foldTimer;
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

  MonitorBacklog get _backlog => MonitorBacklog(
    userId: userId,
    runNo: runNo,
    events: List.of(_queue),
    leftAt: _leftAt,
    leftInPicker: _leftInPicker,
    folded: {for (final MapEntry(:key, :value) in _folded.entries) key.name: value},
  );

  Future<void> start() async {
    if (_started || _stopped) return;
    _started = true;
    final saved = await store.load(activityId);
    if (_stopped) return;
    if (saved != null && saved.userId == userId && saved.runNo == runNo) {
      _queue.addAll(saved.events);
      // Left the paper and never came back on this device before (killed App, closed tab): finish it now.
      final left = saved.leftAt;
      if (left != null) _queueLeave(left, _clock(), picker: saved.leftInPicker);
      // Signals folded before the reload go now.
      for (final MapEntry(:key, :value) in saved.folded.entries) {
        final s = MonitorSignal.values.asNameMap()[key];
        if (s != null) _queue.add(_signalEvent(s, value.at, value.count));
      }
    }
    _queue.add({'id': _uuid.v4(), 'kind': 'open', 'at': _clock()});
    _signalSub = _signals?.listen(onSignal);
    if (_listen && web) _stopBrowser = listenBrowserSignals(report);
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
    _detach();
    if (_leftAt != null) {
      _queueLeave(_leftAt!, _clock(), picker: _leftInPicker);
      _leftAt = null;
    }
    _endBlur();
    _closeFold();
    unawaited(_persist());
    unawaited(flush(force: true));
  }

  void _detach() {
    _lifecycle?.dispose();
    _lifecycle = null;
    unawaited(_signalSub?.cancel());
    _signalSub = null;
    _stopBrowser?.call();
    _stopBrowser = null;
    _foldTimer?.cancel();
    _foldTimer = null;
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

  /// `resumed` is the paper on screen; `hidden` / `paused` / `detached` are away; `inactive` is a blurred window on the
  /// Web and the desktop apps, and nothing on a phone (SDD §22.32.5: a pulled-down notification shade or a system dialog is not leaving).
  void onLifecycle(AppLifecycleState s) {
    if (_stopped || !_started) return;
    if (s == AppLifecycleState.inactive) {
      if (windowed && _leftAt == null && _blurAt == null) {
        _blurAt = _clock();
        _blurInPicker = ownPickerOpen;
      }
      return;
    }
    if (s == AppLifecycleState.resumed) {
      final left = _leftAt;
      if (left == null) {
        _endBlur();
        return;
      }
      _blurAt = null;
      _leftAt = null;
      _queueLeave(left, _clock(), picker: _leftInPicker);
      unawaited(_persist());
      unawaited(flush());
    } else if (_leftAt == null) {
      // Hidden after a blur: the leave began when the window blurred.
      final blur = _blurAt;
      _blurAt = null;
      _leftAt = blur ?? _clock();
      _leftInPicker = blur != null ? _blurInPicker : ownPickerOpen;
      unawaited(_persist());
      if (_leftInPicker) return;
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

  /// The window has focus again (or reporting stops): one blur, unless it was UniCou's own picker within its allowance.
  void _endBlur() {
    final blur = _blurAt;
    _blurAt = null;
    if (blur == null) return;
    if (_blurInPicker && _clock() - blur <= ownPickerAllowance.inMilliseconds) return;
    _fold(MonitorSignal.blur, blur);
  }

  /// One signal heard on this device (the browser's checks, the App's native protections): folded with its kind.
  void onSignal(MonitorSignal s) {
    if (_stopped || !_started) return;
    _fold(s, _clock());
  }

  void _fold(MonitorSignal s, int at) {
    final cur = _folded[s];
    _folded[s] = cur == null ? (at: at, count: 1) : (at: cur.at, count: cur.count >= _maxCount ? _maxCount : cur.count + 1);
    _foldTimer ??= Timer(examMonitorFoldWindow, () {
      _foldTimer = null;
      _closeFold();
      unawaited(_persist());
      unawaited(flush());
    });
    unawaited(_persist());
  }

  /// The folded signals become events in the queue (sent with the next flush).
  void _closeFold() {
    _foldTimer?.cancel();
    _foldTimer = null;
    for (final MapEntry(:key, :value) in _folded.entries) {
      _queue.add(_signalEvent(key, value.at, value.count));
    }
    _folded.clear();
  }

  Map<String, Object?> _signalEvent(MonitorSignal s, int at, int count) => {
    'id': _uuid.v4(),
    'kind': s.kind,
    'action': ?s.action,
    'at': at,
    'count': count,
  };

  /// Connectivity came back: send what is owed now instead of waiting for the next retry.
  void onOnline() {
    _attempt = 0;
    unawaited(flush());
  }

  /// Queues one leave; one that began in UniCou's own picker only once it outlasted [ownPickerAllowance].
  void _queueLeave(int left, int back, {bool picker = false}) {
    final returned = back < left ? left : back;
    _leftInPicker = false;
    if (picker && returned - left <= ownPickerAllowance.inMilliseconds) return;
    _queue.add({'id': _uuid.v4(), 'kind': 'leave', 'left_at': left, 'returned_at': returned, if (picker) 'picker': true});
  }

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
        _folded.clear();
        _leftAt = null;
        _blurAt = null;
        _stopped = true;
        _detach();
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
    _retry = Timer(withJitter(d), () => unawaited(flush(force: force)));
  }
}
