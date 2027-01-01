import 'dart:async';
import 'dart:convert';
import 'dart:math' show max;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../core/auth/auth_state.dart';
import '../../core/errors/app_error.dart';
import '../../core/network/retry_policy.dart';
import '../../core/realtime/live_state.dart' show MonitorEvent;
import '../../core/storage/local_store.dart';
import '../../l10n/gen/app_localizations.dart';
import '../activities/activity_models.dart' show MyExamWindow;
import 'exam_item_activity.dart';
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

/// Whether a student's monitoring data is complete, as the server sees it.
enum MonitorData { none, gaps, ok, unknown }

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
    this.data,
    this.gapMs = 0,
    this.lastSeenAt,
    this.blurMs = 0,
    this.noFullscreenMs = 0,
    this.fullscreenUnsupported = false,
    this.pickerMs = 0,
    this.afterSubmit = const (leaves: 0, awayMs: 0, signals: 0, noFullscreenMs: 0),
    this.endsAt,
    this.noLimits = false,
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
    endsAt: (j['ends_at'] as num?)?.toInt(),
    noLimits: j['no_limits'] == true,
    data: switch (j['data']) {
      null => null,
      'none' => MonitorData.none,
      'gaps' => MonitorData.gaps,
      'ok' => MonitorData.ok,
      _ => MonitorData.unknown,
    },
    gapMs: _int(j['gap_ms']),
    lastSeenAt: (j['last_seen_at'] as num?)?.toInt(),
    blurMs: _int(j['blur_ms']),
    noFullscreenMs: _int(j['no_fullscreen_ms']),
    fullscreenUnsupported: j['fullscreen_unsupported'] == true,
    pickerMs: _int(j['picker_ms']),
    afterSubmit: switch (j['after_submit']) {
      final Map<Object?, Object?> a => (
        leaves: _int(a['leave_count']),
        awayMs: _int(a['away_ms']),
        signals: _int(a['signal_count']),
        noFullscreenMs: _int(a['no_fullscreen_ms']),
      ),
      _ => const (leaves: 0, awayMs: 0, signals: 0, noFullscreenMs: 0),
    },
  );

  /// T-EXAM-14: the student's individual window now (null = none).
  final MyExamWindow? window;

  /// The student's own deadline (server time); null: no limit, not started yet, or an older server.
  final int? endsAt;

  /// Started, and their time is over at [nowMs] without a paper handed in. A moment is left for one on its way.
  bool timeUp(int nowMs) => state == PaperState.inProgress && endsAt != null && nowMs > endsAt! + timeUpAfterMs;
  static const timeUpAfterMs = 3000;

  /// The exam page's limits are lifted for this student.
  final bool noLimits;

  /// The run's event cap (500) is reached: later events are not stored.
  final bool capped;

  /// Null: an older server, which says nothing about it.
  final MonitorData? data;

  /// Time without monitoring data, and the last sign of life (server time).
  final int gapMs;
  final int? lastSeenAt;

  /// Time with the window out of focus, and outside the full screen the exam asks for.
  final int blurMs;
  final int noFullscreenMs;
  final bool fullscreenUnsupported;

  /// Time in UniCou's own camera, photo or file picker, within its allowance.
  final int pickerMs;

  /// What came after the hand-in, while the paper could still be revised; in none of the other totals.
  final ({int leaves, int awayMs, int signals, int noFullscreenMs}) afterSubmit;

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
    this.personal = false,
    this.durationSec,
    this.latestEndAt,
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
    personal: j['timing'] == 'personal',
    durationSec: (j['duration_sec'] as num?)?.toInt(),
    latestEndAt: (j['latest_end_at'] as num?)?.toInt(),
  );

  final String status;

  /// T-EXAM-11: proctoring on for this exam.
  final bool enabled;
  final int suspiciousAfterMs;
  final MonitorSummary summary;
  final List<MonitorStudent> students;
  final List<MonitorEvent> events;
  final bool truncated;

  /// The time counts from each student's own start: its length (added time included; null = no limit) and the class end.
  final bool personal;
  final int? durationSec;
  final int? latestEndAt;

  int get suspiciousTotal => students.fold(0, (n, s) => n + s.suspiciousCount);
}

/// Repeats of one signal: the first time, how many, and their total length where it has one.
typedef FoldedSignal = ({int at, int count, int? ms});

/// What the device still owes the server for one paper, kept over a reload or a killed app (Web
/// `localStorage`): events not yet accepted, when the paper left the screen if it has not come back (and whether
/// that began in UniCou's own picker), the signals being folded ([MonitorSignal.name] → first time, count and total
/// length), and since when the paper is handed in (what is folded then came after it).
class MonitorBacklog {
  const MonitorBacklog({
    required this.userId,
    required this.runNo,
    this.events = const [],
    this.leftAt,
    this.leftInPicker = false,
    this.folded = const {},
    this.tab,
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
        if (value case [final num at, final num count, ...final rest])
          '$key': (at: at.toInt(), count: count.toInt(), ms: rest.firstOrNull is num ? (rest.first as num).toInt() : null),
    },
    tab: j['tab'] as String?,
  );

  final String userId;
  final int runNo;
  final List<Map<String, Object?>> events;
  final int? leftAt;
  final bool leftInPicker;
  final Map<String, FoldedSignal> folded;

  /// The reporter that wrote it ([ExamMonitorReporter.tab]).
  final String? tab;

  Map<String, Object?> toJson() => {
    'user': userId,
    'run': runNo,
    'left_at': leftAt,
    if (leftInPicker) 'left_picker': true,
    'events': events,
    if (folded.isNotEmpty)
      'folded': {
        for (final MapEntry(:key, :value) in folded.entries) key: [value.at, value.count, ?value.ms],
      },
    'tab': ?tab,
  };
}

/// Plain storage of [MonitorBacklog]s, keyed by activity id (never the secure store).
class ExamMonitorStore {
  const ExamMonitorStore();

  static StoreKey keyOf(String activityId) => StoreKey.global('exam_monitor.$activityId');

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

  static StoreKey itemsKeyOf(String activityId) => StoreKey.global('exam_items.$activityId');

  /// The time and changes per question kept for this paper ([ExamItemActivity.toJson]), and the reporter that wrote them
  /// ([ExamMonitorReporter.tab]). Another user's or run's are none.
  Future<({Map<String, dynamic> items, String? tab})?> loadItems(String activityId, String userId, int runNo) async {
    try {
      final raw = await const LocalStore().getString(itemsKeyOf(activityId));
      final j = raw == null ? null : jsonDecode(raw) as Map<String, dynamic>;
      if (j == null || j['user'] != userId || j['run'] != runNo) return null;
      return (items: j['items'] as Map<String, dynamic>, tab: j['tab'] as String?);
    } on Object {
      return null;
    }
  }

  Future<void> saveItems(String activityId, String userId, int runNo, Map<String, Object?> items, {String? tab}) async {
    try {
      await const LocalStore().setString(itemsKeyOf(activityId), jsonEncode({'user': userId, 'run': runNo, 'items': items, 'tab': ?tab}));
    } on Object {
      // Best effort: after a reload they begin again, and the server keeps the higher ones.
    }
  }

  static StoreKey ackKeyOf(String activityId) => StoreKey.global('exam_monitor_ack.$activityId');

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

/// How often the server hears that the monitor is running (`beat`), so that a gap shows as one.
const examMonitorBeatEvery = Duration(minutes: 1);

/// How often the time and changes per question are reported (`items`), if they changed; also at the end.
const examMonitorItemsEvery = Duration(minutes: 5);

/// Time outside full screen up to this long is not recorded.
const examMonitorOutsideAllowance = Duration(seconds: 5);

/// A window hidden at most this long after it blurred left with the blur; blurred longer, it was a blur first.
const examMonitorBlurLeads = Duration(seconds: 3);

/// Back in view without the focus for no longer than this: the browser only tells the focus a moment later.
const _focusLag = Duration(seconds: 1);

/// A moment: by the device's clock, and by one that cannot be set back.
typedef _Moment = ({int at, int mono});

/// The refusals after which this paper takes no more reports. Anything else is tried again.
const _finalRefusals = {'exam.errMonitorOff', 'exam.errMonitorClosed', 'exam.errMonitorSubmitted', 'exam.errStaleRun', 'exam.errNotExam'};

/// The API's largest batch.
const _batch = 50;

/// The API's largest `count`.
const _maxCount = 1000;

/// S-EXAM-03 leave-screen detection report: while a paper is being answered, notices it leaving the screen — the App
/// going to the background or another app in front (paused / hidden), a hidden browser tab — and reports, when the
/// student is back, one `leave` with the device's start and end time. The moment it leaves, a best-effort `away` goes
/// out so staff see it live. On start it reports `open` with this device's id, which the server turns into a
/// multi-device event on a second device.
///
/// A blurred window that stays visible (inactive; Web and desktop apps) is a `blur` signal, never suspicious; one that is
/// hidden right after ([examMonitorBlurLeads]) is a leave from the moment it blurred. A browser tab that is back in view
/// while another window has the focus has come back and is blurred. On a phone `inactive` is a notification shade or a system sheet
/// over it and does not count (SDD §22.32.5). While UniCou's own picker is open ([whileOwnPicker]: an answer upload's
/// camera, photos or file dialog), at most for [ownPickerAllowance], a paper off the screen or a blurred window is the
/// signal `picker`, never suspicious; one that lasts longer is a leave marked `picker` with no live `away` (or a blur).
///
/// Other signals ([MonitorSignal]: the browser's clipboard and full screen, the App's split screen, screenshots and
/// recording) are folded per kind for [examMonitorFoldWindow] and sent as one event with a count, so a student writes
/// few rows however often they happen. A blur and the time outside the full screen the exam asks for ([outsideFullscreen])
/// carry their total length.
///
/// Every [examMonitorBeatEvery] a `beat` says that the monitor is running. It is neither queued nor stored: one that could
/// not be sent goes with the next request. With nothing else to report it goes along with the paper's draft
/// ([ExamMonitorReporter.offerBeat]), so that writing is one request a minute, not two.
///
/// Every [examMonitorItemsEvery] and at the end `items` tells the time and changes per question so far
/// ([ExamItemActivity]), if they are not those told last. Like the beat it is not queued: it is built when it is sent, so
/// one that waited has the newest totals. It never goes with the draft; a beat that is due then goes with it.
///
/// Weak network: events are queued (persisted per paper) and sent in batches when the server is reachable
/// again; the server keeps its own receive time, so late events are still in order of arrival and ids make
/// a resent batch count once. A killed App or reloaded page that left the paper finishes the leave on the
/// next start, unless the tab that left it is still open: that one finishes it itself. Only a known final refusal ([_finalRefusals]) drops the backlog and ends the reporting; one event the
/// server does not understand (400) is dropped alone. Nothing is reported after [stop] (time up, exam closed, handed in).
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
    int Function()? elapsed,
    this.focused = browserPageFocused,
    this.tabOpen = browserTabOpen,
    this.onRefused,
  }) : _elapsed = elapsed ?? stopwatchMs(),
       device = device ?? monitorDeviceType(),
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
  bool get windowed => web || monitorDesktopApp(device);
  final bool? isWeb;
  final ExamMonitorStore store;

  /// POST /activities/{aid}/monitor-events with this body; throws [AppError].
  final Future<void> Function(Map<String, Object?> body) send;
  final int Function() _clock;

  /// Milliseconds on a clock that is never set.
  final int Function() _elapsed;

  /// Whether the page has the focus (always, without a browser).
  final bool Function() focused;

  /// Whether the reporter of this name still runs in some tab of this browser.
  final Future<bool> Function(String tab) tabOpen;

  /// The server takes no more of this paper ([_finalRefusals]); reporting has ended.
  final void Function(String code)? onRefused;

  final bool _listen;
  final Stream<MonitorSignal>? _signals;
  AppLifecycleListener? _lifecycle;
  StreamSubscription<MonitorSignal>? _signalSub;
  void Function()? _stopBrowser;
  void Function()? _stopFocus;
  void Function()? _stopTab;
  final List<Map<String, Object?>> _queue = [];
  _Moment? _left;

  /// The current leave began while UniCou's own picker was open.
  bool _leftInPicker = false;

  /// [windowed]: the window lost focus at (while the page stayed visible), and whether UniCou's own picker was open then.
  _Moment? _blur;
  bool _blurInPicker = false;

  /// The window came back into view without the focus: a blur only once that lasts ([_focusLag]).
  bool _blurOnReturn = false;

  /// Signals being folded: first time and count, by kind; sent when [_foldTimer] fires.
  final Map<MonitorSignal, FoldedSignal> _folded = {};
  Timer? _foldTimer;

  /// The exam asks for full screen here: leaving it is reported.
  bool fullscreenAsked = true;

  /// Not in full screen, and since when the present stretch runs: the part from [_outsideFrom] on is not folded yet.
  bool _outside = false;
  _Moment? _outsideFrom;
  bool _outsideCounted = false;
  bool _unsupportedNoted = false;

  Timer? _beat;
  bool _beatDue = false;

  /// False once the server turned a beat away as unknown (an older one).
  bool _beats = true;

  /// Time and changes per question as the API takes them; reported every [examMonitorItemsEvery] and at the end, always all
  /// of them.
  List<Map<String, Object?>> Function()? items;
  ExamItemActivity? _activity;

  /// [items] are those of [a], which are also kept over a reload. Before [start].
  void track(ExamItemActivity a) {
    _activity = a;
    items = a.totals;
  }

  bool _itemsDue = false;

  /// Since the last time they fell due.
  Duration _sinceItems = Duration.zero;

  /// What the server was told last, as JSON (null: not known, as after a reload).
  String? _itemsTold;

  /// False once the server turned them away as unknown (an older one).
  bool _itemsTaken = true;

  /// What was kept is read. Before that nothing is told or written, which would be less than what is there.
  bool _itemsRead = false;

  /// Another open tab keeps them: they are not written over.
  bool _sharesItems = false;

  bool _started = false;
  bool _stopped = false;

  /// The account is gone: nothing goes out any more.
  bool _cancelled = false;

  /// The stored backlog belongs to another open tab: it is neither taken over nor written over.
  bool _shares = false;
  bool _refused = false;
  bool _sending = false;
  int _attempt = 0;
  Timer? _retry;

  /// Retries left for what is still queued after [stop] (the last leave before a hand-in on a weak network).
  int _afterStop = examMonitorRetriesAfterStop;

  static const _uuid = Uuid();

  /// This reporter among those of other tabs, which share the stored backlog.
  final String tab = _uuid.v4();

  /// Events not yet accepted by the server (tests and diagnostics).
  List<Map<String, Object?>> get pending => List.unmodifiable(_queue);

  bool get away => _left != null;

  /// The server ended the reporting; another run of it needs a new reporter.
  bool get refused => _refused;

  _Moment _now() => (at: _clock(), mono: _elapsed());

  /// The device's clock can be set back meanwhile, and the other one may stand still while the device sleeps.
  static int _between(_Moment from, _Moment to) => max(0, max(to.at - from.at, to.mono - from.mono));

  MonitorBacklog get _backlog => MonitorBacklog(
    userId: userId,
    runNo: runNo,
    events: List.of(_queue),
    leftAt: _left?.at,
    leftInPicker: _leftInPicker,
    folded: {for (final MapEntry(:key, :value) in _folded.entries) key.name: value},
    tab: tab,
  );

  Future<void> start() async {
    if (_started || _stopped) return;
    _started = true;
    if (_listen && web) _stopTab = holdBrowserTab(tab);
    final saved = await store.load(activityId);
    if (_stopped) return;
    final owner = saved?.tab;
    if (saved != null && saved.userId == userId && owner != null && await tabOpen(owner)) _shares = true;
    if (_stopped) return;
    if (saved != null && !_shares && saved.userId == userId && saved.runNo == runNo) {
      final known = {for (final e in _queue) e['id']};
      _queue.addAll(saved.events.where((e) => !known.contains(e['id'])));
      _unsupportedNoted = _unsupportedNoted || _queue.any((e) => e['id'] == _unsupportedId);
      // Left the paper and never came back on this device before (killed App, closed tab): finish it now.
      final left = saved.leftAt;
      if (left != null) {
        final ms = max(0, _clock() - left);
        if (saved.leftInPicker && ms <= ownPickerAllowance.inMilliseconds) {
          _queue.add(_signalEvent(MonitorSignal.picker, (at: left, count: 1, ms: ms)));
        } else {
          _queueLeave(left, ms, picker: saved.leftInPicker);
        }
      }
      // Signals folded before the reload go now.
      for (final MapEntry(:key, :value) in saved.folded.entries) {
        final s = MonitorSignal.values.asNameMap()[key];
        if (s != null) _queue.add(_signalEvent(s, value));
      }
    }
    if (_activity case final a?) {
      final kept = await store.loadItems(activityId, userId, runNo);
      // An open tab that owes nothing has no backlog, but its totals.
      final owner = kept?.tab;
      _sharesItems = _shares || (owner != null && await tabOpen(owner));
      if (_stopped) return;
      if (kept != null) a.restore(kept.items);
    }
    _itemsRead = true;
    _queue.add({'id': _uuid.v4(), 'kind': 'open', 'at': _clock()});
    _signalSub = _signals?.listen(onSignal);
    if (_listen && web) {
      _stopBrowser = listenBrowserSignals(report, paper: '$activityId:$userId:$runNo');
      _stopFocus = listenBrowserFocus(onFocus);
    }
    _beatDue = _beats;
    _beat = Timer.periodic(examMonitorBeatEvery, (_) {
      _foldOutside();
      _beatDue = _beats;
      _sinceItems += examMonitorBeatEvery;
      if (_sinceItems >= examMonitorItemsEvery) {
        _sinceItems = Duration.zero;
        _dueItems();
      }
      offerBeat?.call();
      unawaited(flush());
    });
    offerBeat?.call();
    await _persist();
    await flush();
  }

  /// Body fields every request carries: the run, this device and its type.
  Map<String, Object?> get _device => {
    'run_no': runNo,
    'device_id': deviceId,
    'client': device.client,
    'os': device.os,
    'browser': ?device.browser,
  };

  /// No more reporting (handed in, time up, the exam closed, page left). What is queued is still sent, with
  /// a few retries ([examMonitorRetriesAfterStop]) while the exam is still open.
  void stop() {
    if (_stopped) return;
    _stopped = true;
    _detach();
    _endLeave();
    _endBlur();
    _endOutside();
    _closeFold();
    _dueItems();
    unawaited(_persist());
    if (!_cancelled) unawaited(flush(force: true));
  }

  void _detach() {
    _lifecycle?.dispose();
    _lifecycle = null;
    unawaited(_signalSub?.cancel());
    _signalSub = null;
    _stopBrowser?.call();
    _stopBrowser = null;
    _stopFocus?.call();
    _stopFocus = null;
    _stopTab?.call();
    _stopTab = null;
    _foldTimer?.cancel();
    _foldTimer = null;
    _beat?.cancel();
    _beat = null;
    _beatDue = false;
    _activity?.running = false;
  }

  /// Stops; a pending retry of what is still queued keeps running (bounded) and then ends by itself.
  void dispose() => stop();

  /// Stopped, and nothing more will be sent.
  bool get done => _stopped && !_sending && ((_queue.isEmpty && !_itemsDue) || _cancelled || !(_retry?.isActive ?? false));

  /// Stops at once and sends nothing more, retries included (sign-out, another account). What was still owed stays on the
  /// device for this account.
  void cancel() {
    _cancelled = true;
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
      if (windowed && _left == null && _blur == null) _beginBlur();
      return;
    }
    if (s == AppLifecycleState.resumed) {
      if (_left == null) {
        if (focused()) _endBlur();
        return;
      }
      _endLeave();
      // The tab is in front again, but the student is in another window.
      if (windowed && !focused()) _beginBlur(onReturn: true);
      _beginOutside();
      unawaited(_persist());
      unawaited(flush());
    } else if (_left == null) {
      final now = _now();
      final blur = _blur;
      // Hidden right after a blur: the leave began when the window blurred.
      final joined = blur != null && _between(blur, now) <= examMonitorBlurLeads.inMilliseconds;
      if (!joined) _endBlur();
      _blur = null;
      _endOutside(at: joined ? blur : now);
      _left = joined ? blur : now;
      _leftInPicker = joined ? _blurInPicker : ownPickerExcuses.value;
      unawaited(_persist());
      _keepItems();
      if (_leftInPicker) return;
      // Live signal only: not queued, never retried.
      unawaited(
        send({
          ..._device,
          'events': [
            {'id': _uuid.v4(), 'kind': 'away', 'at': _left!.at},
          ],
        }).catchError((Object _) {}),
      );
    }
  }

  /// The browser window has the focus. The App is not told when the page was in view already.
  void onFocus() {
    if (!_stopped && _started && _left == null) _endBlur();
  }

  void _beginBlur({bool onReturn = false}) {
    _blur = _now();
    _blurInPicker = ownPickerExcuses.value;
    _blurOnReturn = onReturn;
  }

  /// The window has focus again (or reporting stops): one blur, or UniCou's own picker within its allowance.
  void _endBlur() {
    final blur = _blur;
    _blur = null;
    if (blur == null) return;
    final ms = _between(blur, _now());
    if (_blurOnReturn && ms <= _focusLag.inMilliseconds) return;
    final picker = _blurInPicker && ms <= ownPickerAllowance.inMilliseconds;
    _fold(picker ? MonitorSignal.picker : MonitorSignal.blur, blur.at, ms: ms);
  }

  /// Back on the paper (or reporting stops): one leave, or UniCou's own picker within its allowance.
  void _endLeave() {
    final left = _left;
    _left = null;
    _blur = null;
    if (left == null) return;
    final ms = _between(left, _now());
    if (_leftInPicker && ms <= ownPickerAllowance.inMilliseconds) {
      _fold(MonitorSignal.picker, left.at, ms: ms);
    } else {
      _queueLeave(left.at, ms, picker: _leftInPicker);
    }
    _leftInPicker = false;
  }

  /// One signal heard on this device (the browser's checks, the App's native protections): folded with its kind.
  void onSignal(MonitorSignal s) {
    if (_stopped || !_started || (s == MonitorSignal.fullscreenExit && !fullscreenAsked)) return;
    _fold(s, _clock());
  }

  /// [more]: the rest of something already counted, unless it opens an event of its own.
  void _fold(MonitorSignal s, int at, {int? ms, bool more = false}) {
    final cur = _folded[s];
    _folded[s] = cur == null
        ? (at: at, count: 1, ms: ms)
        : (
            at: cur.at,
            count: more || cur.count >= _maxCount ? cur.count : cur.count + 1,
            ms: ms == null && cur.ms == null ? null : (cur.ms ?? 0) + (ms ?? 0),
          );
    _foldTimer ??= Timer(examMonitorFoldWindow, () {
      _foldTimer = null;
      _foldOutside();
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
      _queue.add(_signalEvent(key, value));
    }
    _folded.clear();
  }

  Map<String, Object?> _signalEvent(MonitorSignal s, FoldedSignal f) => {
    'id': _uuid.v4(),
    'kind': s.kind,
    'action': ?s.action,
    'at': f.at,
    'count': f.count,
    'duration_ms': ?f.ms,
    if (s.internal) 'internal': true,
  };

  /// The paper is open without the full screen it asks for, or no longer so. Said again it changes nothing.
  void outsideFullscreen(bool outside) {
    if (_stopped || outside == _outside) return;
    _outside = outside;
    outside ? _beginOutside() : _endOutside();
  }

  /// Not while the page is left: that is a leave.
  void _beginOutside() {
    if (!_outside || _left != null) return;
    _outsideFrom = _now();
    _outsideCounted = false;
  }

  /// What has passed of the stretch so far is folded, so that a page that is killed loses little of it.
  void _foldOutside({_Moment? at}) {
    final from = _outsideFrom;
    if (from == null) return;
    final now = at ?? _now();
    final ms = _between(from, now);
    if (ms == 0 || (!_outsideCounted && ms <= examMonitorOutsideAllowance.inMilliseconds)) return;
    _fold(MonitorSignal.noFullscreen, from.at, ms: ms, more: _outsideCounted);
    _outsideFrom = now;
    _outsideCounted = true;
  }

  void _endOutside({_Moment? at}) {
    _foldOutside(at: at);
    _outsideFrom = null;
  }

  static const _unsupportedId = 'fullscreen-unsupported';

  /// This browser has no full screen: noted once per paper. The id is always the same, so the server keeps one.
  void fullscreenUnsupported() {
    if (_stopped || _unsupportedNoted) return;
    _unsupportedNoted = true;
    _queue.add({'id': _unsupportedId, 'kind': MonitorSignal.noFullscreen.kind, 'action': 'unsupported', 'at': _clock()});
    // Before the start nothing is written: what an earlier page left behind is still to be read.
    if (!_started) return;
    unawaited(_persist());
    unawaited(flush());
  }

  /// Connectivity came back: send what is owed now instead of waiting for the next retry.
  void onOnline() {
    _attempt = 0;
    unawaited(flush());
  }

  /// Queues one leave of [ms]. The server knows it by its start, so every tab that finishes it gives the same.
  void _queueLeave(int left, int ms, {bool picker = false}) {
    _queue.add({'id': _uuid.v4(), 'kind': 'leave', 'left_at': left, 'returned_at': left + ms, if (picker) 'picker': true});
  }

  Future<void> _persist() async {
    if (!_shares) await store.save(activityId, _backlog);
  }

  List<Map<String, Object?>> _itemsNow() {
    try {
      return items?.call() ?? const [];
    } on Object {
      return const [];
    }
  }

  /// The time and changes per question are to be reported, unless the server has just these.
  void _dueItems() {
    _keepItems();
    if (!_itemsRead || !_itemsTaken) return;
    final now = _itemsNow();
    if (now.isNotEmpty && jsonEncode(now) != _itemsTold) _itemsDue = true;
  }

  void _keepItems() {
    final kept = _itemsRead && !_sharesItems ? _activity?.toJson() : null;
    if (kept != null && kept.isNotEmpty) unawaited(store.saveItems(activityId, userId, runNo, kept, tab: tab));
  }

  /// A beat's minute, the first one at the start: whoever has a request of its own to send does so now and can [takeBeat]
  /// for it. Offered every time, so that its own minutes run with these.
  void Function()? offerBeat;

  /// The beat is on its way with another request, until [beatDone].
  bool _beatOut = false;
  bool get _beatReady => _beatDue && !_beatOut;

  /// Whether the caller's request is to carry the beat, which goes with the events or [items] when there are any; it then
  /// says how that went ([beatDone]).
  bool takeBeat() {
    if (!_beatReady || _queue.isNotEmpty || _itemsDue || _sending || _stopped || _cancelled) return false;
    return _beatOut = true;
  }

  /// [taken]: the server has the beat. If not, it goes by itself, and the server says why it takes none.
  void beatDone({required bool taken}) {
    _beatOut = false;
    if (taken) {
      _beatDue = false;
      _attempt = 0;
    }
    unawaited(flush());
  }

  /// Sends the queue (and a beat and [items] that are due) in batches of [_batch]; keeps it on any failure that is not
  /// final and retries with back-off. A batch the server does not understand goes again event by event, without the one at
  /// fault.
  Future<void> flush({bool force = false}) async {
    if (_cancelled || _sending || (_queue.isEmpty && !_beatReady && !_itemsDue) || (_stopped && !force)) return;
    _sending = true;
    _retry?.cancel();
    _retry = null;
    var single = false;
    try {
      while (!_cancelled && (_queue.isNotEmpty || _beatReady || _itemsDue)) {
        final beat = _beatReady && (!single || _queue.isEmpty);
        final batch = _queue.take(single ? 1 : _batch - (beat ? 1 : 0) - (_itemsDue ? 1 : 0)).toList();
        var totals = const <Map<String, Object?>>[];
        if (_itemsDue && (!single || (batch.isEmpty && !beat))) {
          // Due again while these are on their way (the end) is another report.
          _itemsDue = false;
          totals = _itemsNow();
        }
        final count = batch.length + (beat ? 1 : 0) + (totals.isEmpty ? 0 : 1);
        if (count == 0) continue;
        try {
          await send({
            ..._device,
            'events': [
              ...batch,
              if (beat) {'id': _uuid.v4(), 'kind': 'beat', 'at': _clock()},
              if (totals.isNotEmpty) {'id': _uuid.v4(), 'kind': 'items', 'at': _clock(), 'items': totals},
            ],
          });
          if (totals.isNotEmpty) _itemsTold = jsonEncode(totals);
        } on Object catch (e) {
          if (totals.isNotEmpty) _itemsDue = true;
          if (e is! AppError || e.status != 400) rethrow;
          if (count > 1) {
            single = true;
            continue;
          }
          if (beat) _beats = false;
          if (totals.isNotEmpty) _itemsTaken = _itemsDue = false;
        }
        if (_cancelled) return;
        _queue.removeRange(0, batch.length);
        if (beat) _beatDue = false;
        _attempt = 0;
        if (batch.isNotEmpty) await _persist();
      }
    } on AppError catch (e) {
      if (_cancelled) return;
      if (_finalRefusals.contains(e.code)) {
        _queue.clear();
        _folded.clear();
        _left = null;
        _blur = null;
        _outsideFrom = null;
        _stopped = true;
        _refused = true;
        _itemsDue = false;
        _detach();
        _keepItems();
        await _persist();
        onRefused?.call(e.code);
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
    if (_cancelled) return;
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

/// The reporters of this device, so that none outlives the account it reports for.
class ExamMonitors {
  final Set<ExamMonitorReporter> _all = {};

  void add(ExamMonitorReporter m) => _all
    ..removeWhere((r) => r.done)
    ..add(m);

  /// Only those of [userId] go on (null: nobody is signed in).
  void keep(String? userId) => _all.removeWhere((r) {
    if (r.userId == userId) return false;
    r.cancel();
    return true;
  });
}

/// Every reporter is added here when it is made.
final examMonitorsProvider = Provider<ExamMonitors>((ref) {
  final all = ExamMonitors();
  ref.listen(authStateProvider, (_, auth) {
    if (auth is! AuthUnknown) all.keep(auth is SignedIn ? auth.userId : null);
  });
  return all;
});
