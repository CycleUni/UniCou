import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../core/auth/auth_state.dart';
import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/layout/selection_gate.dart';
import '../../core/network/retry_policy.dart' show withJitter;
import '../../core/platform/desktop_shell.dart';
import '../../core/platform/device_id.dart';
import '../../core/realtime/course_changed.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/realtime/live_state.dart';
import '../../core/theme/app_icons.dart';
import '../../core/time/course_zone.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/math/math_text.dart';
import '../../shared/paper/paper.dart';
import '../../shared/ui/ui.dart';
import '../../shared/uploads/upload_policy.dart';
import '../../shared/widgets/error_view.dart';
import '../../shared/widgets/submitted_receipt.dart' show ReadOnlyAnswer;
import '../activities/activities_repository.dart';
import '../activities/activity_labels.dart';
import '../activities/activity_models.dart';
import '../activities/image_upload_field.dart';
import '../activities/item_sections.dart';
import '../activities/media_image.dart';
import '../activities/paper_watermark.dart';
import '../attendance/check_in_page.dart' show onlineProvider;
import '../courses/courses_repository.dart' show courseZoneProvider;
import '../outbox/outbox.dart';
import '../outbox/outbox_notices.dart';
import '../question_types/hotspot.dart';
import '../question_types/hotspot_view.dart';
import '../question_types/numeric.dart';
import '../question_types/numeric_answer.dart';
import '../question_types/update_needed.dart';
import '../seb/exam_protection.dart';
import 'draft_controller.dart';
import 'early_score.dart';
import 'exam_draft_store.dart';
import 'exam_entry.dart';
import 'exam_focus.dart';
import 'exam_fullscreen.dart';
import 'exam_item_activity.dart';
import 'exam_models.dart';
import 'exam_monitor.dart';
import 'exam_native_protection.dart';
import 'exam_repository.dart';
import 'exam_review.dart';
import 'exam_room.dart';
import 'exam_rules.dart';
import 'explanation_field.dart';
import 'monitor_browser.dart';
import 'my_corrections_card.dart';

/// Retry delays for network / 5xx failures of a hand-in, same Idempotency-Key every time (SDD §16.8).
const examSubmitRetryDelays = [Duration(seconds: 1), Duration(seconds: 2), Duration(seconds: 4)];

/// The answer being composed for one item.
/// How long the paper waits for the server's draft before it shows, and how often that is read at most.
const _draftWait = Duration(seconds: 2);
const _draftEvery = Duration(seconds: 10);

/// How long before the end a hand-in of another device is taken for an automatic one, clocks being what they are (ms).
const _lastSeconds = 5000;

/// How long before the end of the time what is unsent goes to the server once more: 8 to 12 s, so a class is spread.
Duration _endSyncLead() => withJitter(const Duration(seconds: 8));

/// Puts a blank page in place of a paper that is printed ([blankPrint]). Tests give one of their own.
final examPrintProvider = Provider<void Function() Function(String text)>((ref) => blankPrint);

class _Input {
  final Set<String> chosen = {};
  final TextEditingController text = TextEditingController();
  final TextEditingController note = TextEditingController();
  String? fileId;

  /// P1-5: where the picture was tapped.
  TapPoint? point;

  /// T-QST-13: "Other" chosen on a single-choice item (never scores).
  bool other = false;
  final TextEditingController otherText = TextEditingController();

  void clear() {
    chosen.clear();
    text.clear();
    note.clear();
    fileId = null;
    point = null;
    other = false;
    otherText.clear();
  }

  void fill(Answer a) {
    clear();
    chosen.addAll(a.options);
    text.text = a.text ?? '';
    note.text = a.note ?? '';
    fileId = a.fileId;
    point = a.point;
    if (a.number case final n?) text.text = formatNumber(n);
    other = a.isOther;
    otherText.text = a.other ?? '';
  }

  /// Nothing at all in it, not even something that is no answer yet.
  bool get blank =>
      chosen.isEmpty && text.text.isEmpty && note.text.isEmpty && fileId == null && point == null && !other && otherText.text.isEmpty;

  Answer answerFor(ActivityItem item) {
    if (item.isHotspot) return Answer(point: point);
    if (item.isNumeric) return Answer(number: parseNumber(text.text));
    if (item.isImage) {
      final n = note.text.trim();
      return Answer(fileId: fileId, note: n.isEmpty ? null : n);
    }
    if (item.type == 'text') return Answer(text: text.text.trim());
    if (item.type == 'single' && item.allowOther && other) return Answer(other: otherText.text.trim());
    return Answer(options: chosen.toList()..sort());
  }

  bool touched(ActivityItem item) => item.isHotspot
      ? point != null
      : item.isNumeric
      // Something that is not a number yet is not an answer.
      ? parseNumber(text.text) != null
      : item.isImage
      ? fileId != null
      : (item.type == 'text'
            ? text.text.trim().isNotEmpty
            : chosen.isNotEmpty || (item.allowOther && other && otherText.text.trim().isNotEmpty));

  /// "Other" chosen without writing anything (not an answer: blocks handing in).
  bool otherEmpty(ActivityItem item) => item.type == 'single' && item.allowOther && other && otherText.text.trim().isEmpty;

  void dispose() {
    text.dispose();
    note.dispose();
    otherText.dispose();
  }
}

/// Whether an answer read from the server's draft still answers [item] as the paper has it now: a changed question or an
/// option that is gone would show broken, or have the whole hand-in refused.
bool _fits(ActivityItem item, Answer a) {
  if (item.isUnsupported) return false;
  if (item.isHotspot) return a.point != null;
  if (item.isNumeric) return a.number != null;
  if (item.isImage) return a.fileId != null;
  if (item.type == 'text') return a.text?.trim().isNotEmpty ?? false;
  if (!item.isChoice) return false;
  if (a.isOther) return item.type == 'single' && item.allowOther && a.other!.trim().isNotEmpty;
  final known = {for (final o in item.options) o.id};
  return a.options.isNotEmpty && a.options.every(known.contains) && (item.type == 'multi' || a.options.length == 1);
}

/// [a] as this page would send it, so that it can be compared with what is here.
Answer _asHere(ActivityItem item, Answer a) {
  final input = _Input()..fill(a);
  final same = input.answerFor(item);
  input.dispose();
  return same;
}

/// Keys of the first item stay unprefixed; later items get `item{i}-` (same scheme as the live answer view).
String _k(int i, String name) => i == 0 ? name : 'item$i-$name';

/// S-EXAM-01/02 a scored exam for a student: the paper in the student's own stable order (opening it
/// starts the attempt), countdown, every change saved as a local draft and restored after a reload,
/// a review before handing in, whole-paper hand-in (same Idempotency-Key on every retry; auto hand-in when the
/// time is up), and what `exam.review` leaves of it afterwards: the paper with, once revealed, the score, the key and each
/// item's explanation; without key and explanation; or no question at all. A hand-in is final. While it can be written on it stands in the [ExamRoom], in pages of the size the teacher set;
/// handed in or closed it is all on one page.
class ExamAnswerView extends ConsumerStatefulWidget {
  const ExamAnswerView({super.key, required this.courseId, required this.activityId, this.paper, this.mine, this.onWithheld});
  final String courseId;
  final String activityId;

  /// The paper and my answers as the page around this one just read them (null: this view reads them itself).
  final Activity? paper;
  final Future<MyResponse>? mine;

  /// This exam shows its questions no more: whoever still holds [paper] or [mine] lets go of them.
  final VoidCallback? onWithheld;

  @override
  ConsumerState<ExamAnswerView> createState() => _ExamAnswerViewState();
}

class _ExamAnswerViewState extends ConsumerState<ExamAnswerView> {
  final Map<String, _Input> _inputs = {};
  Activity? _exam;
  Object? _loadError;
  bool _handedOver = false;
  MySubmission? _submission;

  /// My score so far, until the results are published (null: not told).
  EarlyScore? _early;

  /// Reads the score once the paper is final (`early_score_wait_ms`).
  Timer? _earlyAgain;
  final Map<String, MyAnswer> _mine = {};

  /// Local changes not handed in yet (kept over a refresh, saved as the draft).
  bool _dirty = false;
  bool _restored = false;

  /// Something was written on this page itself (not only restored from the draft) since it opened or was handed in.
  bool _written = false;
  bool _busy = false;
  bool _autoTried = false;
  Object? _error;
  List<String> _sentItems = const [];

  /// One key per hand-in attempt, reused on every retry; a changed paper gets a new one.
  String? _key;

  /// What [_key] went out with besides the answers (`from_draft`, `changed`): the same key with another is a mismatch
  /// (SDD §22.70).
  String? _keyWith;

  /// S-EXAM-03: reports leaving the paper while it can be answered (one per run).
  ExamMonitorReporter? _monitor;

  /// Time and changes per question for [_monitor], one each. Nothing here waits for it or shows it.
  ExamItemActivity? _activity;

  /// The question last touched or jumped to, and the one the student is at: the only one on the page, else [_touched]
  /// if it is there.
  String? _touched;
  String? _at;

  /// The App or the tab is in view, also while its window is not in use; and whether [_activity] runs.
  late bool _visible = _inView(WidgetsBinding.instance.lifecycleState);
  bool _counting = false;

  static bool _inView(AppLifecycleState? s) => s == null || s == AppLifecycleState.resumed || s == AppLifecycleState.inactive;

  /// What the last build wanted of [_monitor]; [_syncMonitor] follows after the frame.
  ({bool on, int runNo, bool fullscreen, int? endsAt, String? window})? _monitorWant;

  /// The line a print of this paper shows in its place now, and what ends that.
  String? _blankText;
  void Function()? _endBlank;

  /// The server said the paper is closed while it can be answered here: asked again a while later.
  Timer? _monitorAgain;

  /// Web, an exam that asks for full screen: whether the paper is covered (exam_fullscreen.dart).
  late final ExamFullscreenControl _full;

  /// An exam that asks for it: whether the paper is covered because its window is not in use (exam_focus.dart).
  late final ExamFocusControl _focus;

  /// T-EXAM-11: `<user>:<run>` whose proctoring notice was accepted on this device (null: not yet).
  String? _acked;

  /// My deadline as the last build had it (written down with a hand-in).
  int? _myEndsAt;

  /// The receipt and the outbox notice sit at the top of the paper; handing in from the bottom scrolls
  /// back to them, so "did it go?" is answered where the student is looking (D2).
  final _scroll = ScrollController();

  /// The questions to come back to (item ids) and the page I am on, from 0 (it can point beyond a paper that got
  /// shorter: see [_pages]). Neither is an answer: they never touch [_dirty], [_written] or the outbox.
  Set<String> _marks = {};
  int _page = 0;

  /// Marked or turned a page here: a draft read later no longer says where I am.
  bool _placed = false;

  final _room = GlobalKey<ExamRoomState>();
  final _errorKey = GlobalKey();
  final _pageFocus = FocusNode(debugLabel: 'exam page', skipTraversal: true);

  /// The review before handing in shows instead of a page. A step in the room, not a route: the questions, the time and
  /// the monitor stay. Not kept over a reload.
  bool _reviewing = false;

  /// How far down the page the student was when the review opened.
  double _leftAt = 0;
  final _reviewFocus = FocusNode(debugLabel: 'exam review', skipTraversal: true);
  final _reviewButton = FocusNode(debugLabel: 'exam review button');
  final _receiptFocus = FocusNode(debugLabel: 'exam receipt', skipTraversal: true);

  /// [_mine] is what the server has (false: my answers could not be read, so nothing is said about how many).
  bool _mineRead = false;

  /// Goes up when what the server said before no longer holds: my hand-in was accepted, or a new run began. A read begun
  /// before that is not shown but made again ([_load]).
  int _epoch = 0;

  /// Reads in the order they began, and the latest one shown: an older one that comes in after it is dropped.
  int _reads = 0;
  int _readShown = 0;

  /// The latest `rev` of my hand-in this page knows, and one heard of while its own was on the way.
  int _rev = 0;
  int _revWhileBusy = 0;

  /// The time ran out while a hand-in was on its way: if that one is turned away for the moment only, one more goes.
  bool _ranOut = false;

  /// Something was typed in the very frame the paper went out: not part of it.
  bool _typedLate = false;

  /// Questions (item ids) whose picture is still on its way up, and those it was so for when the paper was sent.
  final Set<String> _uploads = {};
  Set<String> _sentWithout = {};

  /// Pictures that arrived after the paper was sent without them. They become answers only if that hand-in fails, or
  /// the student says so: putting them in would silently withdraw the hand-in.
  final Map<String, String> _late = {};

  /// The accepted hand-in lacks a picture that was still on its way up.
  bool _leftOut = false;

  /// The server's draft (SDD §22.70) as read, not looked at yet: the paper is not there, or is being handed in.
  ({ExamServerDraft? draft})? _arrived;

  /// The read under way or just done ([_draftRest]), and the next try after a failed one.
  Future<void>? _draftRead;
  Timer? _draftRest;

  /// Asked for again during [_draftRest]: read once more after it.
  bool _draftAgain = false;
  Timer? _draftRetry;
  late final AppLifecycleListener _resumed;

  /// The head of each question, by item id: where the list and a refused answer lead to.
  final Map<String, ({GlobalKey key, FocusNode focus})> _heads = {};

  ({GlobalKey key, FocusNode focus}) _head(String itemId) =>
      _heads.putIfAbsent(itemId, () => (key: GlobalKey(), focus: FocusNode(debugLabel: 'exam question', skipTraversal: true)));

  /// T-EXAM-14: reads the paper again when my make-up begins ([_makeupAt], server time).
  Timer? _makeupTimer;

  /// Sends the draft shortly before my time ends ([_endSyncFor]).
  Timer? _endSync;
  int? _endSyncFor;
  int? _makeupAt;

  String get _aid => widget.activityId;
  ActivitiesRepository get _repo => ref.read(activitiesRepositoryProvider);
  ExamDraftStore get _store => ref.read(examDraftStoreProvider);

  /// This paper's draft: debounced local writes, the server copy and the "saved at" state (SDD §16.8, §22.70).
  late final DraftController _drafts;
  late final String _draftUser;
  Outbox get _outbox => ref.read(outboxProvider.notifier);
  String get _userId => switch (ref.read(authStateProvider)) {
    SignedIn(:final userId) => userId,
    _ => '',
  };

  /// The paper is closed for me (set by build): only then can a `grades` hint mean a score to read.
  bool _closedForMe = false;

  _Input _input(String itemId) => _inputs.putIfAbsent(itemId, _Input.new);

  @override
  void initState() {
    super.initState();
    // `ref` is gone by dispose(), where the pending change is still written: everything it needs is held here.
    _draftUser = _userId;
    _desktop = ref.read(desktopShellProvider);
    _full = ExamFullscreenControl(ref.read(examBrowserProvider))..addListener(_onFullscreen);
    _focus = ref.read(examFocusProvider)()..addListener(_onFocus);
    final repo = ref.read(examRepositoryProvider);
    final session = ProviderScope.containerOf(context, listen: false);
    // A draft also goes out as the page goes, and the page can go because the account did: these answers are not the next
    // one's, and once the App went with the page nothing is sent.
    bool stillMine() {
      try {
        final auth = session.read(authStateProvider);
        return auth is SignedIn && auth.userId == _draftUser;
      } on Object {
        return false;
      }
    }

    _drafts = DraftController(
      store: _store,
      userId: _draftUser,
      activityId: _aid,
      snapshot: _draftSnapshot,
      upload: (d, seq) async {
        // Handed in and not touched since: the server has more than a draft.
        if (!_dirty || !stillMine()) return null;
        Future<ExamDraftSaved> save({String? beatOf, void Function()? onBeat}) =>
            repo.saveDraft(_aid, seq, d.answers, runNo: d.runNo, base: d.seq, beatOf: beatOf, onBeat: onBeat);
        final m = _monitor;
        final carries = m != null && m.runNo == d.runNo && m.takeBeat();
        var taken = false;
        try {
          if (!carries) return await save();
          try {
            return await save(beatOf: m.deviceId, onBeat: () => taken = true);
          } on AppError catch (e) {
            // A server from before the beat could come along refuses the whole request.
            if (e.status != 400) rethrow;
            return await save();
          } finally {
            m.beatDone(taken: taken);
          }
        } on AppError catch (e) {
          // The paper is over, or a new run began: asking again every interval would get the same answer until the page is left.
          if (!const {'live.errClosed', 'live.errAlreadyAnswered', 'exam.errStaleRun'}.contains(e.code)) rethrow;
          return null;
        }
      },
      mayUploadLeft: stillMine,
      onNewer: (newer) {
        if (!mounted) return;
        _arrived = (draft: newer);
        setState(_takeDraft);
      },
      held: true,
    )..startUpload();
    // Back from another device, perhaps: this page may be older than what was written there.
    _resumed = AppLifecycleListener(
      onResume: () => unawaited(_readDraft()),
      onStateChange: (s) {
        _visible = _inView(s);
        _runActivity();
      },
    );
    _load(initial: true);
  }

  @override
  void dispose() {
    _scroll.dispose();
    // Before the inputs go: a pending change is read and written now.
    _drafts.dispose();
    _makeupTimer?.cancel();
    _earlyAgain?.cancel();
    _endSync?.cancel();
    _draftRest?.cancel();
    _draftRetry?.cancel();
    _resumed.dispose();
    _full.dispose();
    _focus.dispose();
    _monitorAgain?.cancel();
    _monitor?.dispose();
    _blankPrint(null);
    _desktop?.answering(this, false);
    for (final i in _inputs.values) {
      i.dispose();
    }
    for (final f in [_pageFocus, _reviewFocus, _reviewButton, _receiptFocus]) {
      f.dispose();
    }
    for (final h in _heads.values) {
      h.focus.dispose();
    }
    super.dispose();
  }

  /// macOS and Windows: no writing help and no menu commands while the paper can be answered.
  DesktopShell? _desktop;

  /// Printing the page gives [text] alone; null: it prints as it is.
  void _blankPrint(String? text) {
    if (text == _blankText) return;
    _endBlank?.call();
    _blankText = text;
    _endBlank = text == null ? null : ref.read(examPrintProvider)(text);
  }

  /// Proctoring runs exactly while the paper can be answered; a new run gets a new reporter,
  /// and so does a paper the server had closed and that is open again (more time, a make-up, a reopened exam).
  void _syncMonitor() {
    final want = _monitorWant!;
    _monitorAgain?.cancel();
    var m = _monitor;
    if (m != null && (!want.on || m.runNo != want.runNo || m.refused)) {
      m.dispose();
      m = _monitor = null;
      _activity = null;
    }
    if (!want.on) return;
    final fresh = m == null;
    if (m == null) {
      final repo = ref.read(examRepositoryProvider);
      m = _monitor = ExamMonitorReporter(
        activityId: _aid,
        userId: _userId,
        runNo: want.runNo,
        deviceId: ref.read(deviceIdProvider),
        store: ref.read(examMonitorStoreProvider),
        send: (body) => repo.reportMonitor(_aid, body),
        onRefused: (code) {
          if (!mounted || code != 'exam.errMonitorClosed') return;
          _monitorAgain = Timer(examMonitorBeatEvery, _syncMonitor);
        },
      );
      m.offerBeat = () {
        if (mounted) _drafts.turn();
      };
      m.track(_activity = ref.read(examItemActivityProvider)());
      _counting = false;
      _runActivity();
      ref.read(examMonitorsProvider).add(m);
    }
    _tellFullscreen();
    if (fresh) unawaited(m.start());
  }

  /// The time per question runs while the paper is monitored, in view and not covered. Coming back to it is a sign of the
  /// student, as a touch is.
  void _runActivity() {
    final on = (_monitorWant?.on ?? false) && _visible && !_full.covered && !_focus.covered;
    if (on == _counting) return;
    _counting = on;
    _activity?.running = on;
    if (on) _activity?.active(_at);
  }

  /// The student is at this question: pressed or focused something of it, or went there.
  void _touch(String itemId) {
    _touched = _at = itemId;
    _activity?.active(itemId);
  }

  void _tellFullscreen() {
    final m = _monitor;
    if (m == null) return;
    m.fullscreenAsked = _full.asked;
    m.outsideFullscreen(_full.outside);
    if (_full.unsupported) m.fullscreenUnsupported();
  }

  void _onFullscreen() {
    if (!mounted) return;
    _tellFullscreen();
    _runActivity();
    setState(() {});
  }

  void _onFocus() {
    if (!mounted) return;
    _runActivity();
    setState(() {});
  }

  /// A re-read after something the whole class hears at once (settled, results released), spread by [spreadFetch].
  void _loadIfMounted() {
    if (mounted) _load();
  }

  /// [ask]: whether the entry page has a say first; not for the read it just let through.
  Future<void> _load({bool initial = false, bool? ask}) async {
    // Reading an open paper starts it: an exam that opened (or began a new run) under this page is confirmed first.
    final run = ref.read(liveProvider(widget.courseId)).activities[_aid]?.runNo;
    if ((ask ?? !initial) && !ExamEntryScope.admits(context, runNo: run)) return;
    final read = ++_reads;
    final epoch = _epoch;
    try {
      // What the page read to learn that this is an exam serves the first load.
      final paper = _handedOver ? null : widget.paper;
      final myRead = _handedOver ? null : widget.mine;
      _handedOver = true;
      final a = paper ?? await _repo.get(_aid);
      MyResponse? mine;
      try {
        mine = await (myRead ?? _repo.myResponse(_aid));
      } on Object {
        // The paper itself still shows; answers come with the next refresh.
      }
      // Also later reads: a paper that opens now (a make-up begins) gets the draft kept for it.
      final draft = initial || !_dirty ? await _store.load(_userId, _aid) : null;
      if (!mounted) return; // the page was left while reading: `ref` is gone
      // A hand-in still on this device (waiting, or refused) keeps its draft even once the paper is closed.
      final owedEntry = draft == null ? null : await ref.read(outboxStoreProvider).load(_aid, userId: _userId);
      final owed = owedEntry != null && owedEntry.send.userId == _userId;
      if (!mounted) return;
      final acked = a.exam?.monitor == true && await ref.read(examMonitorStoreProvider).acknowledged(_aid, _userId, a.runNo);
      // The first time the paper waits a moment for the server's draft, so it does not show empty first.
      final opened = _exam == null;
      if (opened && _writable(a, mine?.submission ?? a.mySubmission)) {
        await _readDraft(first: true).timeout(_draftWait, onTimeout: () {});
      }
      if (!mounted || read < _readShown) return;
      // From before my hand-in was accepted, or before a new run: it would put the page back. What else it said is read
      // again.
      if (epoch != _epoch) return await _load(ask: ask ?? !initial);
      _readShown = read;
      final shown = _exam != null && _exam!.runNo == a.runNo;
      final before = _submission?.handedIn ?? false;
      var arrived = false;
      setState(() {
        if (_exam != null && !shown) _emptyPaper();
        _exam = a;
        if (acked) _acked = '$_userId:${a.runNo}';
        _loadError = null;
        final told = mine?.submission ?? a.mySubmission;
        // Within a run nothing takes a hand-in back: an answer that does not know mine is older than it.
        if (before && shown && told != null && !told.handedIn) {
          mine = null;
        } else {
          _submission = told ?? _submission;
        }
        arrived = shown && !before && (_submission?.handedIn ?? false);
        if (arrived) _forgetPlace();
        if (mine case final m?) {
          _mineRead = true;
          _early = m.earlyScore;
          _earlyAgain?.cancel();
          if (m.earlyScoreWaitMs case final wait? when wait > 0) {
            _earlyAgain = Timer(Duration(milliseconds: wait), _loadIfMounted);
          }
          _mine
            ..clear()
            ..addEntries([for (final r in m.results) MapEntry(r.itemId, r)]);
        }
        _toHandedIn();
        if (!_dirty) _fillFromServer();
        if (draft != null) _restore(a, draft, keep: owed);
        _takeDraft();
      });
      _withhold();
      if (!opened) unawaited(_readDraft());
      if (arrived) _toReceipt();
    } on AppError catch (e) {
      if (!mounted) return;
      setState(() => _loadError = e);
    } on Object catch (e) {
      if (mounted) setState(() => _loadError = e);
    }
  }

  bool _writable(Activity a, MySubmission? sub) => a.status == 'open' && !(sub?.handedIn ?? false);

  /// Reads the server's draft (SDD §22.70) of a paper that can be answered: when it is loaded and when the App comes back
  /// to the front, at most every [_draftEvery] (the server allows 10 a minute). It holds nothing up. Until one read got
  /// through, no draft is sent from here, so a failed one is tried again at the pace of the uploads.
  Future<void> _readDraft({bool first = false}) {
    if (!mounted || (!first && (_exam == null || !_writable(_exam!, _submission)))) return Future.value();
    if (_draftRest != null) {
      _draftAgain = !first;
      return _draftRead ?? Future.value();
    }
    _draftAgain = false;
    _draftRest = Timer(_draftEvery, () {
      _draftRest = null;
      if (_draftAgain) unawaited(_readDraft());
    });
    _draftRetry?.cancel();
    _draftRetry = null;
    final epoch = _epoch;
    Future<void> read() async {
      try {
        final got = await ref.read(examRepositoryProvider).readDraft(_aid);
        if (!mounted || epoch != _epoch) return;
        _arrived = (draft: got);
        if (_exam != null) setState(_takeDraft);
      } on Object {
        if (mounted && epoch == _epoch) _draftRetry = Timer(_drafts.retryEvery, () => unawaited(_readDraft()));
      }
    }

    return _draftRead = read();
  }

  /// My answers on this page (not those of a paper that is handed in, which the form shows too).
  Map<String, Answer> get _here => {
    if (_dirty)
      for (final i in _paperItems)
        if (_input(i.id!).touched(i)) i.id!: _input(i.id!).answerFor(i),
  };

  /// Something here is not in the server's draft as this device knows it, was emptied here since, or may be older there.
  bool get _unsent => _changedItems.isNotEmpty;

  /// Those questions (item ids), in the order of the paper.
  List<String> get _changedItems {
    if (!_dirty) return const [];
    final here = _here, known = _drafts.synced, tried = _drafts.tried;
    return [
      for (final i in _paperItems)
        if (changedHere(here[i.id], known[i.id], tried[i.id])) i.id!,
    ];
  }

  /// The server's draft, once read, onto the paper, question by question. Inside a [setState].
  ///
  /// What was changed here since the draft this device knew stays; everything else is as the server has it, also what was
  /// emptied there. An answer sent from here without word whether it arrived, and different there in a later draft, was
  /// seen and changed there; unless what is there was sent from here too, before it. Only what really changes is written
  /// into a field. Restoring is not writing.
  void _takeDraft() {
    final a = _exam;
    // What is being handed in, or waits to be, stays as it is; if that fails this is looked at then.
    if (_arrived == null || a == null || _busy || _pending) return;
    final d = _arrived!.draft;
    _arrived = null;
    if (!_writable(a, _submission)) return;
    _drafts.release();
    // None, or an older one than this device already knows: read before its last upload arrived.
    if (d == null || d.seq <= (_drafts.known ?? 0)) return;
    final known = _drafts.synced, tried = _drafts.tried;
    final theirs = <String, Answer>{};
    var filled = false;
    for (final i in _paperItems) {
      final id = i.id!, input = _input(id);
      final raw = d.answers[id];
      if (raw != null && !_fits(i, raw)) continue;
      final there = raw == null ? null : _asHere(i, raw);
      if (there != null) theirs[id] = there;
      final here = _dirty && input.touched(i) ? input.answerFor(i) : null;
      if (sameAnswer(here, there)) continue;
      final tries = tried[id] ?? const <ExamTry>[];
      if (changedHere(here, known[id], tries) || (here == null && !input.blank)) {
        final mine = sameAnswer(there, known[id]) || tries.any((t) => t.mark == answerMark(there));
        final seenThere = !mine && tries.isNotEmpty && tries.last.mark == answerMark(here) && d.seq > tries.last.seq;
        if (!seenThere) continue;
      }
      there == null ? input.clear() : input.fill(there);
      filled = true;
    }
    _drafts.took(d.seq, theirs);
    if (filled) {
      _dirty = _restored = true;
      _key = null;
    }
    if (_dirty) _drafts.merged(unsent: _unsent);
  }

  void _fillFromServer() {
    for (final i in _inputs.values) {
      i.clear();
    }
    for (final r in _mine.values) {
      _input(r.itemId).fill(r.answer);
    }
  }

  bool get _pending => ref.read(outboxProvider)[_aid]?.pending ?? false;

  /// `exam.review`: `full`, `paper` (no key, no explanation) or `score` (no question at all once it is over).
  static String _reviewOf(Activity a, LiveActivity? live) {
    final said = a.exam?.review ?? 'full';
    return said == 'full' ? (live?.review ?? said) : said;
  }

  /// Handed in, and the exam shows no question any more: this device keeps none either, nor my answers. Not only the paper
  /// here: also the local draft, the pictures, the live copy and what the page around this one read.
  void _withhold() {
    final a = _exam;
    if (a == null || _busy || !(_submission?.handedIn ?? false)) return;
    if (_reviewOf(a, ref.read(liveProvider(widget.courseId)).activities[_aid]) != 'score') return;
    final inputs = _inputs.values.toList();
    forgetMedia(ref, {
      for (final i in a.items) ...[?i.mediaFileId, ?i.explanationFileId, for (final o in i.options) ?o.mediaFileId],
      for (final i in inputs) ?i.fileId,
      for (final m in _mine.values) ?m.answer.fileId,
    });
    setState(() {
      _exam = a.copyWith(items: const []);
      _inputs.clear();
      _mine.clear();
      _late.clear();
      _uploads.clear();
      _sentItems = const [];
      _arrived = null;
      _dirty = _written = _restored = false;
      _forgetPlace();
    });
    // Their fields are gone after this frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final i in inputs) {
        i.dispose();
      }
    });
    unawaited(_drafts.clear());
    ref.read(liveProvider(widget.courseId).notifier).dropExamItems(_aid);
    widget.onWithheld?.call();
  }

  /// Handed in: the paper shown is the one the server has, not what this device never got there. Inside a [setState].
  void _toHandedIn() {
    if (!(_submission?.handedIn ?? false) || !_mineRead || _busy) return;
    _dirty = _written = _restored = false;
    _late.clear();
    _fillFromServer();
  }

  /// A new run is a new, empty paper. Inside a [setState].
  void _emptyPaper() {
    _epoch++;
    // What is still on its way was the old paper: it says nothing about this one.
    _busy = false;
    _forgetPlace();
    for (final i in _inputs.values) {
      i.clear();
    }
    _mine.clear();
    _submission = null;
    _early = null;
    _earlyAgain?.cancel();
    _dirty = _written = false;
    _restored = false;
    _autoTried = _ranOut = false;
    _key = null;
    _error = null;
    _rev = _revWhileBusy = 0;
    _uploads.clear();
    _sentWithout = {};
    _late.clear();
    _leftOut = _typedLate = false;
    _arrived = null;
    _draftRest?.cancel();
    _draftRetry?.cancel();
    _draftRest = _draftRetry = null;
    _draftAgain = false;
    _drafts.hold();
  }

  /// The hand-in that went without them did not go through: the pictures are answers now. Inside a [setState].
  /// Their questions, for [_activity] once the paper has them.
  List<String> _takeLate() {
    if (_late.isEmpty) return const [];
    final taken = _late.keys.toList();
    for (final e in _late.entries) {
      _input(e.key).fileId = e.value;
    }
    _late.clear();
    _dirty = _written = true;
    _key = null;
    _drafts.changed();
    return taken;
  }

  /// [_takeLate] for a hand-in settled in the background, counted once the paper has them.
  void _keepLate() {
    var late = const <String>[];
    setState(() => late = _takeLate());
    for (final i in late) {
      _activity?.arrived(i);
    }
  }

  /// A picture finished uploading, or ([fileId] null) was taken away.
  void _picture(String itemId, String? fileId) {
    final item = _paperItems.where((i) => i.id == itemId).firstOrNull;
    if (item == null) return; // the questions are gone
    if (fileId != null && (_busy || (_pending && _sentWithout.contains(itemId)))) {
      setState(() => _late[itemId] = fileId);
      return;
    }
    _changed(item, () => _input(itemId).fileId = fileId, arrived: fileId != null);
  }

  /// A draft of this student and run, while the paper can still be answered.
  void _restore(Activity a, ExamDraft draft, {bool keep = false}) {
    final handedIn = _submission?.handedIn ?? false;
    final mine = draft.userId == _userId && draft.runNo == a.runNo;
    final usable = mine && a.status == 'open' && !handedIn;
    if (!usable) {
      // T-EXAM-14: a make-up still to come keeps the answers written before (the paper reads closed until then).
      if (!(mine && (keep || (a.myWindow?.pending ?? false)))) unawaited(_drafts.clear());
      return;
    }
    if (!_placed) {
      _marks = draft.marks.intersection({for (final i in a.items) ?i.id});
      _page = draft.page;
    }
    // T-EXAM-13: only answers to the items of my paper (the server's draw), never another paper's.
    final answers = draft.answersFor([
      for (final i in a.items)
        if (i.id != null) i.id!,
    ]);
    if (_drafts.known == null) _drafts.restore(draft);
    // Emptied here since the server had it, or since it was sent without word, is a change too.
    final unsent = anyChangedHere(answers, draft.synced ?? const {}, draft.tried);
    if (answers.isEmpty && !unsent) return;
    // If every restored answer matches what is already in the form, keep it clean so we do not trigger a remote draft upload.
    final same =
        [
          for (final i in a.items)
            if (i.id != null && answers.containsKey(i.id!)) i,
        ].every((i) => jsonEncode(_input(i.id!).answerFor(i).toJson()) == jsonEncode(answers[i.id!]!.toJson())) &&
        answers.length == a.items.where((i) => i.id != null && _input(i.id!).touched(i)).length;
    if (same && answers.isNotEmpty) return;
    for (final e in answers.entries) {
      _input(e.key).fill(e.value);
    }
    _dirty = _restored = true;
    if (unsent) _drafts.changed(); // the restored answers also go to the server
  }

  /// The paper as it is now (null before it is read): what the local draft and the server copy hold.
  ExamDraft? _draftSnapshot() {
    final a = _exam;
    if (a == null) return null;
    // Only the page or a mark changed. A paper that is handed in or not open has no such place, and a draft kept for it
    // (a make-up to come) stays as it is.
    if (!_dirty && (a.status != 'open' || (_submission?.handedIn ?? false))) return null;
    return ExamDraft(
      userId: _draftUser,
      runNo: a.runNo,
      savedAt: DateTime.now().millisecondsSinceEpoch,
      items: [
        for (final i in a.items)
          if (i.id != null) i.id!,
      ],
      // Nothing written here: the form shows the server's answers. As this device's draft they would replace newer ones
      // from another device later.
      answers: _here,
      marks: _marks,
      page: _page,
    );
  }

  void _forgetPlace() {
    _marks = {};
    _page = 0;
    _placed = false;
    _touched = null;
    _reviewing = false;
  }

  List<ActivityItem> get _paperItems => [
    for (final i in _exam?.items ?? const <ActivityItem>[])
      if (i.id != null) i,
  ];

  /// The pages, and which of them shows.
  ({List<List<ActivityItem>> pages, int at}) get _pages {
    final pages = examPages(_paperItems, _exam?.exam?.pageSize);
    return (pages: pages, at: _page.clamp(0, pages.length - 1));
  }

  void _toggleMark(String itemId) {
    setState(() {
      if (!_marks.remove(itemId)) _marks.add(itemId);
      _placed = true;
    });
    _drafts.placeChanged();
  }

  /// To [page]: from its top, or at the question [itemId]. The focus goes along, so a screen reader and the Tab key go on
  /// from there.
  void _goTo(int page, {String? itemId}) {
    if (_reviewing) setState(() => _reviewing = false);
    if (page != _pages.at) {
      setState(() {
        _page = page;
        _placed = true;
      });
      _drafts
        ..placeChanged()
        ..syncRemote();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (itemId == null) {
        if (_scroll.hasClients) _scroll.jumpTo(0);
        _pageFocus.requestFocus();
        return;
      }
      final head = _head(itemId);
      if (head.key.currentContext case final at?) unawaited(Scrollable.ensureVisible(at));
      head.focus.requestFocus();
    });
  }

  /// To the question at [index] of the whole paper, on whatever page it is.
  void _goToQuestion(int index) {
    final items = _paperItems;
    if (index >= items.length) return;
    final id = items[index].id!;
    _touch(id);
    _goTo(_pages.pages.indexWhere((p) => p.any((i) => i.id == id)), itemId: id);
  }

  /// The button is always in view, what it answered may not be: the question at fault, or the message.
  void _showError() {
    final l10n = AppLocalizations.of(context);
    final wrong = _paperItems.indexWhere((i) => _fieldError(l10n, i.id!) != null);
    if (wrong >= 0) return _goToQuestion(wrong);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_errorKey.currentContext case final at? when mounted) unawaited(Scrollable.ensureVisible(at, alignment: 0.5));
    });
  }

  /// The student changed the answer to [item] in [f], or by typing it ([typed]: the field has it already).
  /// [arrived]: a picture finished uploading, wherever the student is by now.
  void _changed(ActivityItem item, VoidCallback f, {bool typed = false, bool arrived = false}) {
    // In the frame the paper went out: too late for it, and it must not withdraw it.
    if (_busy) {
      _typedLate = true;
      return;
    }
    final id = item.id!, input = _input(id);
    var late = const <String>[];
    var same = false;
    setState(() {
      late = _takeLate();
      final before = input.answerFor(item);
      f();
      same = sameAnswer(before, input.answerFor(item));
      _dirty = _written = true;
      _key = null; // a different paper is a different request (body hash)
      _error = null;
    });
    // What was waiting to be sent is no longer what the paper says: it takes another hand-in.
    unawaited(_outbox.discard(_aid));
    _drafts.changed();
    // Last: whatever goes wrong in the counting, the answer is on the paper.
    for (final i in late) {
      _activity?.arrived(i);
    }
    if (arrived) {
      _activity?.arrived(id);
      return;
    }
    _touch(id);
    if (typed) {
      _activity?.typed(id);
    } else if (!same) {
      // The same choice once more is none.
      _activity?.changed(id);
    }
  }

  void _onLive(LiveActivity? prev, LiveActivity? next) {
    if (next == null) {
      // Settled: scores and the closed state come from D1. The whole class hears it at once, so the read is spread.
      if (prev != null) spreadFetch(_loadIfMounted);
      return;
    }
    if (prev != null && next.runNo != prev.runNo) {
      // Reset (T-LIVE-13). A read may have brought the new paper already: what is written on that stays.
      if (_exam?.runNo != next.runNo) {
        unawaited(_drafts.clear());
        unawaited(_outbox.discard(_aid));
        _room.currentState?.closeList();
        setState(_emptyPaper);
      }
      _load();
      return;
    }
    // Open again, or more time: when that runs out the paper hands itself in again.
    final a = _exam;
    final end = a == null ? next.studentEndsAt : examDeadline(a, next);
    final before = a == null || prev == null ? prev?.studentEndsAt : examDeadline(a, prev);
    if (next.phase == 'open' && prev != null && (prev.phase != 'open' || (before != null && (end == null || end > before)))) {
      _autoTried = _ranOut = false;
      // Read while my time was over: it says closed, and may have come without its questions.
      if (a != null && a.status != 'open' && !(_submission?.handedIn ?? false)) spreadFetch(_loadIfMounted);
    }
    // My time ran out while others still write (T-EXAM-14), or the teacher ended the exam, maybe before my own countdown
    // fired: hand in what is on the paper now, inside the grace period. The server's draft can be a minute old.
    // Ended by the teacher, a page with nothing of its own sends nothing: the paper may be open on another device or tab,
    // and the server's draft counts. Restored here and never sent is its own.
    if (next.phase != 'open') {
      setState(() {
        _reviewing = false;
        _toHandedIn();
      });
    }
    if (prev?.phase == 'open' &&
        next.phase != 'open' &&
        (next.endedReason == 'time_up' || _written || _busy || (_unsent && !_drafts.held))) {
      _timeUp();
    }
    if (next.revealed != (prev?.revealed ?? next.revealed)) spreadFetch(_loadIfMounted);
    // Handed in, or changed again, on another device. My own hand-in is told here too: its rev is known by then, or as
    // soon as its answer is in.
    if (next.submissionRev > (prev?.submissionRev ?? 0)) _heardRev(next.submissionRev);
  }

  /// Another device handed in while something here never got to the server, within the last seconds: most likely it did so
  /// by itself, from the server's draft. For 10 s what was changed here still goes into that paper (SDD §22.70); into one
  /// the student handed in it does not. Only restored here, and the server's draft never read: that can be older than what was handed in there.
  bool get _lastChance {
    final a = _exam;
    if (a == null || _autoTried || _pending || (_submission?.handedIn ?? false)) return false;
    if ((_drafts.held && !_written) || !_unsent) return false;
    final liveState = ref.read(liveProvider(widget.courseId));
    final live = liveState.activities[_aid];
    final endsAt = examDeadline(a, live);
    return endsAt != null && liveState.serverNow() >= endsAt - _lastSeconds;
  }

  void _heardRev(int rev) {
    if (_busy) {
      _revWhileBusy = rev;
    } else if (_lastChance) {
      _timeUp();
    } else if (rev > _rev) {
      _rev = rev;
      _leftOut = false;
      _load();
    }
  }

  /// The question whose "Other" is picked but empty (T-QST-13): it would not be sent. True: the student is on the way there.
  bool _blockedByOther() {
    final n = _paperItems.indexWhere((i) => _input(i.id!).otherEmpty(i));
    if (n < 0) return false;
    UToaster.of(context).show(AppLocalizations.of(context).examOtherEmpty(n + 1));
    _goToQuestion(n);
    return true;
  }

  void _openReview() {
    if (_busy || _reviewing || _blockedByOther()) return;
    _leftAt = _scroll.hasClients ? _scroll.offset : 0;
    setState(() {
      _reviewing = true;
      _error = null;
    });
    _drafts.syncRemote();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_scroll.hasClients) _scroll.jumpTo(0);
      _reviewFocus.requestFocus();
    });
  }

  /// Back to where the student was, on the button that led here.
  void _leaveReview() {
    if (!_reviewing) return;
    setState(() => _reviewing = false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_scroll.hasClients) _scroll.jumpTo(_leftAt.clamp(0, _scroll.position.maxScrollExtent));
      _reviewButton.requestFocus();
    });
  }

  /// Handed in: the page starts with the receipt, and so does whoever cannot see it.
  void _toReceipt() {
    _scrollToReceipt();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _receiptFocus.requestFocus();
    });
  }

  void _scrollToReceipt() {
    if (!_scroll.hasClients) return;
    final reduce = MediaQuery.disableAnimationsOf(context);
    unawaited(_scroll.animateTo(0, duration: reduce ? Duration.zero : const Duration(milliseconds: 250), curve: Curves.easeOut));
  }

  /// At the end of the time, with nothing here that the server's draft has not: another device may have gone on from it,
  /// so the server takes the draft it holds (SDD §22.70). A press sends what the page shows.
  bool get _leftToServer => !_unsent;

  /// Whole-paper hand-in (S-EXAM-01), from the review or ([auto]) because the time is up or the teacher ended the exam.
  /// Nothing is awaited before [_busy] is set, so of a press and the end of the time only the first one sends.
  Future<void> _submit({bool auto = false}) async {
    final a = _exam;
    // Off the review (the time ran out in this very frame, or it went out already) a press is late.
    if (a == null || _busy || (!auto && !_reviewing)) return;
    // Already handed in and waiting: that one goes, not a second request.
    if (ref.read(outboxProvider)[_aid]?.pending ?? false) {
      unawaited(_outbox.flush());
      return;
    }
    if (!auto && _blockedByOther()) return;
    final items = _paperItems;
    final fromDraft = auto && _leftToServer;
    // By itself, with something here the server has not: only that goes into the paper, the rest is as the server has it.
    // Another device may have gone on with other questions.
    final changed = auto && !fromDraft ? _changedItems : null;
    final answers = <String, Answer>{
      for (final i in items)
        if (_input(i.id!).touched(i)) i.id!: _input(i.id!).answerFor(i),
    };
    _sentItems = answers.keys.toList();
    final epoch = _epoch;
    // What became of it: accepted, or turned away for the moment only (too many requests, signed out).
    var accepted = false, forNow = false;
    // The local copy is written before the hand-in goes out (it is what survives a failed or refused one).
    unawaited(_drafts.flush());
    setState(() {
      _busy = true;
      _error = null;
      _typedLate = false;
      _sentWithout = {..._uploads};
    });
    final sentWith = fromDraft ? 'from_draft' : changed?.join(' ');
    if (sentWith != _keyWith) _key = null;
    _keyWith = sentWith;
    final key = _key ??= const Uuid().v7();
    try {
      final r = await _outbox.send(
        PendingSend(
          kind: SendKind.exam,
          targetId: _aid,
          courseId: widget.courseId,
          userId: _userId,
          key: key,
          runNo: a.runNo,
          answers: answers,
          pressedAt: ref.read(liveProvider(widget.courseId)).serverNow(),
          savedAt: DateTime.now().millisecondsSinceEpoch,
          endsAt: _myEndsAt,
          auto: auto,
          fromDraft: fromDraft,
          changed: changed,
        ),
        // Known offline: queue at once instead of spending the retry delays proving it (D1).
        retryDelays: (ref.read(onlineProvider).value ?? true) ? examSubmitRetryDelays : const [],
      );
      // A new run began meanwhile: this was the old paper.
      if (!mounted || epoch != _epoch) return;
      // null: the server could not be reached. It is written down and goes out later; the notice at the
      // top says so, and the paper scrolls to it (likewise to the receipt when it did arrive).
      if (r is! SubmissionReceipt) return _scrollToReceipt();
      accepted = true;
      // Maybe not what was sent: the server took its draft, or the rest from it (§22.70). The whole class is here at the end:
      // spread.
      final reread = r.fromDraft || r.merged;
      setState(() {
        _epoch++;
        if (r.rev > _rev) _rev = r.rev;
        _leftOut = _sentWithout.isNotEmpty || _late.isNotEmpty;
        _late.clear();
        _early = r.earlyScore;
        _submission = MySubmission(
          id: r.submissionId,
          status: _submission?.status == 'graded' ? 'graded' : 'submitted',
          startedAt: _submission?.startedAt,
          submittedAt: r.acceptedAt,
        );
        for (final e in answers.entries) {
          _mine[e.key] = MyAnswer(itemId: e.key, answer: e.value, rev: r.answers[e.key] ?? r.rev, submittedAt: r.acceptedAt);
        }
        // What the server has: nothing that came in after the press is part of it.
        _fillFromServer();
        _mineRead = !reread;
        _dirty = _written = false;
        _restored = false;
        _key = null;
        _forgetPlace();
      });
      _toReceipt();
      if (reread) spreadFetch(_loadIfMounted);
    } on AppError catch (e) {
      if (!mounted || epoch != _epoch) return;
      forNow = e.isThrottled || e.isUnauthorized;
      setState(() => _error = e);
      if (e.code == 'live.errAlreadyAnswered') {
        // Handed in elsewhere: show the paper as the server has it.
        _key = null;
        _dirty = false;
        _late.clear();
        _forgetPlace();
        unawaited(_drafts.clear());
        await _load();
      } else if (!auto) {
        _showError();
      }
    } on Object catch (e) {
      if (!mounted || epoch != _epoch) return;
      setState(() => _error = e);
      if (!auto) _showError();
    } finally {
      if (mounted) _sent(answers, accepted: accepted, forNow: forNow, mine: accepted || epoch == _epoch);
    }
  }

  /// The hand-in with [answers] is no longer on its way: accepted, waiting in the outbox, or turned away. Not [mine]:
  /// a new run began meanwhile.
  void _sent(Map<String, Answer> answers, {required bool accepted, required bool forNow, required bool mine}) {
    if (!mine) return;
    // [_busy] ends below.
    if (accepted) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _withhold() : null);
    final again = _ranOut && !accepted && !_pending && forNow;
    var late = const <String>[];
    setState(() {
      _busy = false;
      if (_ranOut && !again) _autoTried = true;
      _ranOut = false;
      if (accepted) return;
      if (_pending) {
        // What waits is what the page shows.
        if (_typedLate) {
          for (final i in _paperItems) {
            final input = _input(i.id!);
            answers[i.id!] == null ? input.clear() : input.fill(answers[i.id!]!);
          }
        }
      } else {
        if (_typedLate) {
          _dirty = _written = true;
          _key = null;
          _drafts.changed();
        }
        late = _takeLate();
        _takeDraft();
      }
      _toHandedIn();
    });
    final rev = _revWhileBusy;
    _revWhileBusy = 0;
    if (rev > _rev) _heardRev(rev);
    if (again) _timeUp();
    for (final i in late) {
      _activity?.arrived(i);
    }
  }

  /// T-EXAM-14: a pending make-up opens at [startsAt] (server time); the paper is read again then.
  void _armMakeup(int? startsAt, int offsetMs) {
    if (startsAt == _makeupAt) return;
    _makeupAt = startsAt;
    _makeupTimer?.cancel();
    _makeupTimer = null;
    if (startsAt == null) return;
    final wait = startsAt - (DateTime.now().millisecondsSinceEpoch + offsetMs);
    _makeupTimer = Timer(Duration(milliseconds: wait < 0 ? 0 : wait + 500), () {
      if (mounted) _load();
    });
  }

  /// [endsAt]: when my time to write ends (null: none, or nothing to write). Uploads are a minute apart and wait longer after
  /// failures, so without this the last ones could be missing at the server when the page does not get through at the end.
  void _armEndSync(int? endsAt) {
    if (endsAt == _endSyncFor) return;
    _endSyncFor = endsAt;
    _endSync?.cancel();
    _endSync = null;
    if (endsAt == null) return;
    final wait = endsAt - ref.read(liveProvider(widget.courseId)).serverNow() - _endSyncLead().inMilliseconds;
    if (wait > 0) _endSync = Timer(Duration(milliseconds: wait), _drafts.syncNow);
  }

  void _timeUp() {
    if (_reviewing) setState(() => _reviewing = false);
    final a = _exam;
    if (a == null || _autoTried) return;
    if (_busy) {
      _ranOut = true;
      return;
    }
    final handedIn = _submission?.handedIn ?? false;
    if (handedIn) {
      if (_dirty) setState(_toHandedIn);
      return;
    }
    // Even a blank paper is handed in, so the attempt counts (S-EXAM-01).
    _autoTried = true;
    _room.currentState?.closeList();
    // Already handed in and waiting for the connection: that one goes, not a second request.
    if (ref.read(outboxProvider)[_aid]?.pending ?? false) {
      unawaited(_outbox.flush());
      return;
    }
    _submit(auto: true);
  }

  /// A hand-in that went on in the background was settled.
  void _onSent(SendState? prev, SendState? next) {
    // Settled in the background: bring the notice / receipt at the top into view (D2).
    if (mounted && (next == SendState.delivered || next == SendState.refused || next == SendState.reopened)) _scrollToReceipt();
    if (next == SendState.delivered) {
      final receipt = ref.read(outboxProvider)[_aid]?.receipt;
      setState(() {
        // Settled while the page still waits for it: it is no longer on its way.
        _busy = false;
        // The server has it, though the read below may be slow: nothing sends it again meanwhile.
        _submission = MySubmission(
          id: _submission?.id ?? '',
          status: _submission?.status == 'graded' ? 'graded' : 'submitted',
          startedAt: _submission?.startedAt,
          submittedAt: receipt is SubmissionReceipt ? receipt.acceptedAt : null,
        );
        _epoch++;
        if (receipt is SubmissionReceipt && receipt.rev > _rev) _rev = receipt.rev;
        _leftOut = _sentWithout.isNotEmpty || _late.isNotEmpty;
        _late.clear();
        _early = receipt is SubmissionReceipt ? receipt.earlyScore : null;
        _mineRead = false;
        _dirty = _written = false;
        _restored = false;
        _key = null;
        _error = null;
        _forgetPlace();
      });
      _withhold();
      _toReceipt();
      _load();
    } else if (next == SendState.reopened) {
      // The new time is mine to use: it hands itself in again when it runs out.
      _key = null;
      _autoTried = _ranOut = false;
      _keepLate();
      _load();
    } else if (next == SendState.refused || next == SendState.reset) {
      _key = null;
      _keepLate();
      _load();
    } else if (next == null && !_busy && (prev == SendState.waiting || prev == SendState.sending)) {
      // Given up without a word: a newer hand-in of mine is at the server, from another device. (Or withdrawn here.)
      _load();
    }
  }

  String? _fieldError(AppLocalizations l10n, String itemId) {
    final e = _error;
    if (e is! AppError || e.fields.isEmpty) return null;
    final n = _sentItems.indexOf(itemId);
    if (n < 0) return null;
    for (final f in e.fields.entries) {
      if (f.key.startsWith('answers.$n.')) return ErrorCodeMapper.field(l10n, f.value);
    }
    return null;
  }

  /// Leaving an item for another (focus moves on) sends the draft to the server without waiting for the timer.
  /// Not [shown] (on another page) it stays in place unseen: its text, and a picture on its way up, live on.
  Widget _item(
    BuildContext context,
    int index,
    ActivityItem item, {
    required Widget? heading,
    required bool shown,
    required bool canEdit,
    required bool showScore,
    required bool showKey,
  }) {
    final child = Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (focused) => focused ? _touch(item.id!) : _drafts.syncRemote(),
      child: Listener(
        onPointerDown: (_) => _touch(item.id!),
        child: _question(context, index, item, heading: heading, canEdit: canEdit, showScore: showScore, showKey: showKey),
      ),
    );
    return Visibility(
      key: ValueKey('exam-slot-${item.id}'),
      visible: shown,
      maintainState: true,
      child: SelectionGate(enabled: shown, offstage: !shown, child: child),
    );
  }

  /// Ruled off from the one before like on a printed paper, not a card. [showScore]: what I got for it. [showKey]: the
  /// right answer and the explanation too. [heading]: of the part that begins or goes on here.
  Widget _question(
    BuildContext context,
    int index,
    ActivityItem item, {
    required Widget? heading,
    required bool canEdit,
    required bool showScore,
    required bool showKey,
  }) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final c = context.appColors;
    final input = _input(item.id!);
    final mine = _mine[item.id];
    final fieldError = _fieldError(l10n, item.id!);
    final marked = _marks.contains(item.id);
    final head = _head(item.id!);
    return Padding(
      key: ValueKey('exam-item-$index'),
      padding: const EdgeInsets.only(bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ?heading,
          RuleDivider(strong: canEdit),
          const SizedBox(height: 8),
          Wrap(
            key: head.key,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              ExamLanding(
                focus: head.focus,
                child: Text(
                  [l10n.actItemNo(index + 1), actTypeLabel(l10n, item.type)].join(' · '),
                  style: canEdit ? theme.textTheme.labelLarge : theme.textTheme.labelLarge?.copyWith(color: c.inkSoft),
                ),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      showScore && mine?.score != null
                          ? examScoreOf(l10n, mine!.score, item.points)
                          : l10n.examPointsValue(formatScore(item.points)),
                      key: ValueKey(_k(index, 'exam-item-score')),
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: showScore ? theme.colorScheme.primary : (canEdit ? null : c.muted),
                      ),
                    ),
                  ),
                  if (canEdit) ...[
                    const SizedBox(width: 8),
                    UButton(
                      key: ValueKey(_k(index, 'exam-mark')),
                      variant: marked ? UButtonVariant.secondary : UButtonVariant.quiet,
                      compact: true,
                      // Which question, for whoever hears the button alone.
                      semanticLabel: l10n.actItemNo(index + 1),
                      onPressed: () => _toggleMark(item.id!),
                      icon: AppIcons.flag,
                      label: Text(marked ? l10n.examMarked : l10n.examMark),
                    ),
                  ],
                ],
              ),
            ],
          ),
          const SizedBox(height: 4),
          MathText(item.prompt, textKey: ValueKey(_k(index, 'exam-prompt')), style: theme.textTheme.titleMedium),
          if (item.mediaFileId != null && !item.isHotspot) ...[
            const SizedBox(height: 8),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: MediaImage(fileId: item.mediaFileId!),
            ),
          ],
          const SizedBox(height: 12),
          if (item.isUnsupported)
            const UpdateNeeded()
          else if (item.isNumeric)
            NumericAnswer(
              fieldKey: ValueKey(_k(index, 'exam-number')),
              controller: input.text,
              enabled: canEdit && !_busy,
              expected: showKey ? item.expected : null,
              onChanged: () => _changed(item, () {}, typed: true),
            )
          else if (item.isHotspot && item.mediaFileId != null) ...[
            if (canEdit) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(l10n.hotspotTapHint)),
            HotspotImage(
              key: ValueKey(_k(index, 'exam-hotspot')),
              fileId: item.mediaFileId!,
              mine: canEdit ? input.point : (mine?.answer.point ?? input.point),
              regions: showKey ? item.hotspot?.regions ?? const [] : const [],
              onTap: canEdit && !_busy ? (p, _) => _changed(item, () => input.point = p) : null,
            ),
          ] else if (item.isChoice) ...[
            for (var i = 0; i < item.options.length; i++)
              _ExamOptionTile(
                key: ValueKey(_k(index, 'exam-option-$i')),
                caption: optionCaption(item.options[i].label, i),
                option: item.options[i],
                multi: item.type == 'multi',
                selected: input.chosen.contains(item.options[i].id),
                showCorrect: showKey,
                onTap: canEdit && !_busy
                    ? () => _changed(item, () {
                        final id = item.options[i].id!;
                        if (item.type == 'single') {
                          input.other = false;
                          input.chosen
                            ..clear()
                            ..add(id);
                        } else if (!input.chosen.remove(id)) {
                          input.chosen.add(id);
                        }
                      })
                    : null,
              ),
            // T-QST-13: "Other" with a free answer (scores 0).
            if (item.type == 'single' && item.allowOther) ...[
              _ExamOptionTile(
                key: ValueKey(_k(index, 'exam-option-other')),
                caption: l10n.liveOtherOption,
                option: ActivityOption(label: l10n.liveOtherOption),
                multi: false,
                selected: input.other,
                showCorrect: false,
                onTap: canEdit && !_busy
                    ? () => _changed(item, () {
                        input.chosen.clear();
                        input.other = true;
                      })
                    : null,
              ),
              if (input.other)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: canEdit
                      ? UTextField(
                          key: ValueKey(_k(index, 'exam-answer-other')),
                          controller: input.otherText,
                          enabled: !_busy,
                          maxLength: 200,
                          hint: l10n.liveOtherHint,
                          onChanged: (_) => _changed(item, () {}, typed: true),
                        )
                      : Text(input.otherText.text, key: ValueKey(_k(index, 'exam-my-other'))),
                ),
            ],
          ] else if (item.isImage) ...[
            if (canEdit)
              ImageUploadField(
                // A picture for the paper of an earlier run is not for this one.
                key: ValueKey('exam-upload-${_exam?.runNo}-${item.id}'),
                courseId: widget.courseId,
                purpose: UploadPurpose.answerImage,
                fileId: input.fileId,
                enabled: !_busy,
                keyPrefix: _k(index, 'exam-image'),
                label: l10n.liveUploadImage,
                onChanged: (id) => _picture(item.id!, id),
                onUploading: (on) => setState(() => on ? _uploads.add(item.id!) : _uploads.remove(item.id!)),
              )
            else if ((mine?.answer.fileId ?? input.fileId) != null)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: MediaImage(
                  fileId: mine?.answer.fileId ?? input.fileId!,
                  url: mine?.answer.fileUrl,
                  expired: mine?.answer.fileExpired ?? false,
                ),
              ),
            if (canEdit && _late.containsKey(item.id))
              Padding(
                key: ValueKey(_k(index, 'exam-image-late')),
                padding: const EdgeInsets.only(top: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(l10n.examPictureLate),
                    if (!_busy)
                      UButton.quiet(
                        key: ValueKey(_k(index, 'exam-image-late-add')),
                        onPressed: () => _changed(item, () {}),
                        label: Text(l10n.examPictureLateAdd),
                      ),
                  ],
                ),
              ),
            const SizedBox(height: 8),
            if (canEdit)
              UTextField(
                key: ValueKey(_k(index, 'exam-note')),
                controller: input.note,
                enabled: !_busy,
                maxLength: item.maxChars ?? 1000,
                label: l10n.liveImageNote,
                onChanged: (_) => _changed(item, () {}, typed: true),
              )
            else if (input.note.text.trim().isNotEmpty)
              ReadOnlyAnswer(input.note.text, key: ValueKey(_k(index, 'exam-my-note'))),
          ] else if (canEdit)
            UTextField(
              key: ValueKey(_k(index, 'exam-text')),
              controller: input.text,
              enabled: !_busy,
              minLines: 3,
              maxLines: 10,
              maxLength: item.maxChars ?? 1000,
              hint: l10n.liveTextHint,
              onChanged: (_) => _changed(item, () {}, typed: true),
            )
          else
            ReadOnlyAnswer(input.text.text, key: ValueKey(_k(index, 'exam-my-text'))),
          if (fieldError != null)
            Text(
              fieldError,
              key: ValueKey(_k(index, 'exam-field-error')),
              style: TextStyle(color: theme.colorScheme.error),
            ),
          // T-EXAM-07: after reveal, the key of a keyed text item next to the student's own score.
          if (showKey && item.isKeyedText)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                l10n.examKeyShown(item.textKeyAnswers.join(' / ')),
                key: ValueKey(_k(index, 'exam-text-key')),
                style: theme.textTheme.bodyMedium?.copyWith(color: context.appColors.success),
              ),
            ),
          if (showKey && item.explanationFileId != null) ...[
            const RuleDivider(height: 24),
            Text(l10n.examExplanation, style: theme.textTheme.labelLarge),
            const SizedBox(height: 8),
            ExplanationView(
              key: ValueKey(_k(index, 'exam-explanation')),
              fileId: item.explanationFileId!,
              saveName: '${_exam?.title ?? 'exam'}-${index + 1}',
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final zone = ref.watch(courseZoneProvider(widget.courseId));
    final liveState = ref.watch(liveProvider(widget.courseId));
    ref.listen<LiveActivity?>(liveProvider(widget.courseId).select((s) => s.activities[_aid]), _onLive);
    // My score moved (a grade, a correction, the results shown): the server hints only once I may see scores (docs/02-SDD.md 9.4.5).
    ref.listen<int?>(liveProvider(widget.courseId).select((s) => s.changedRevision['grades']), (prev, next) {
      if (next == null || next == prev || !_closedForMe) return; // a score can show only on a closed paper: never read a live one
      final named = ref.read(liveProvider(widget.courseId)).changedId['grades'] ?? '';
      if (named.isEmpty || named == _aid) spreadFetch(_loadIfMounted);
    });
    // The page's limits were lifted, for me or the cover for all: maybe while the paper is covered.
    listenCourseChanged(ref, widget.courseId, 'exam_limits', _load, active: () => mounted, onlyId: _aid);
    // T-EXAM-14: my window changed or my make-up began (a student only gets their own).
    ref.listen<int?>(liveProvider(widget.courseId).select((s) => s.examWindows[_aid]?.serial), (_, n) {
      if (n != null) _load();
    });
    ref.listen<SendState?>(outboxProvider.select((m) => m[_aid]?.state), _onSent);
    final a = _exam;
    if (a == null) {
      return _loadError == null
          ? const ULoading()
          : Column(
              children: [
                // Started again without a connection: a hand-in still waiting is said here too.
                OutboxNotices(targetId: _aid, padding: const EdgeInsets.fromLTRB(16, 12, 16, 0)),
                Expanded(
                  child: ErrorView(
                    subject: l10n.examPageTitle,
                    error: _loadError!,
                    describe: ErrorCodeMapper.describe,
                    onRetry: () => _load(initial: true, ask: true),
                  ),
                ),
              ],
            );
    }
    final live = liveState.activities[_aid];
    final phase = live?.phase ?? a.status;
    _closedForMe = phase == 'closed';
    final endsAt = examDeadline(a, live);
    _myEndsAt = endsAt;
    final myState = live?.myWindowState ?? a.myWindow?.state;
    final endedForMe = phase != 'open' && (live != null ? live.endedReason == 'time_up' : a.timeUpForMe);
    final makeupStartsAt = a.myWindow?.startsAt;
    final pendingMakeup = phase != 'open' && myState == 'pending' && makeupStartsAt != null;
    final extraSec = a.myWindow?.extraSec;
    if ((pendingMakeup ? makeupStartsAt : null) != _makeupAt) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _armMakeup(pendingMakeup ? makeupStartsAt : null, liveState.offsetMs);
      });
    }
    final revealed = live?.revealed ?? a.revealed;
    final open = phase == 'open';
    final timeUp = endsAt != null && liveState.serverNow() > endsAt;
    final sub = _submission;
    final handedIn = sub?.handedIn ?? false;
    final canEdit = open && !timeUp && !handedIn;
    final showResult = revealed && phase == 'closed';
    final review = _reviewOf(a, live);
    final showKey = showResult && review == 'full';
    // What the watermark and the blank print go by: open, or only my own time over, and no results yet. A make-up still
    // to come reads time over too, with no question shown.
    final onPaper = (open || endedForMe) && !pendingMakeup && !showResult;
    // Not while it is written on: then the questions are neither shown nor, once it is handed in, held here ([_withhold]).
    final withheld = review == 'score' && !canEdit && !pendingMakeup;
    final online = ref.watch(onlineProvider).value ?? true;
    final pending = ref.watch(outboxProvider.select((m) => m[_aid]?.pending ?? false));
    final sending = ref.watch(outboxProvider.select((m) => m[_aid]?.onItsWay ?? false)) || _busy;
    // Waiting, or not delivered and not dismissed yet.
    final owed = ref.watch(outboxProvider.select((m) => m[_aid] != null && m[_aid]!.state != SendState.delivered));
    ref.listen<AsyncValue<bool>>(onlineProvider, (prev, next) {
      if (next.value != true || prev?.value != false) return;
      _monitor?.onOnline();
      if (!_drafts.held) {
        _drafts.syncNow();
      } else {
        unawaited(
          _readDraft().then((_) {
            if (mounted) _drafts.syncNow();
          }),
        );
      }
    });
    // T-EXAM-11 / S-EXAM-03: only an exam with proctoring on, only after the student accepted the notice,
    // and only while the paper can be answered.
    final runNo = live?.runNo ?? a.runNo;
    final monitorOn = a.exam?.monitor == true;
    final acked = _acked == '$_userId:$runNo';
    final gate = monitorOn && canEdit && !acked;
    final monitoring = monitorOn && acked && canEdit;
    _armEndSync(canEdit ? endsAt : null);
    _desktop?.answering(this, canEdit);
    // SDD §22.28: on the Web the paper is covered while it can be answered and is not in full screen.
    final fullscreen = monitorOn && a.exam?.monitorFullscreen == true;
    final examOnly = ref.watch(examOnlySessionProvider);
    _full.asked = fullscreen && canEdit && acked && !examOnly;
    // Also while its window is not in use, in the desktop Apps too.
    _focus.asked = monitoring && a.exam?.coverOnBlur == true && !examOnly;
    final covered = _full.covered || _focus.covered;
    final want = (on: monitoring, runNo: runNo, fullscreen: _full.asked, endsAt: endsAt, window: myState);
    if (want != _monitorWant) {
      _monitorWant = want;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _syncMonitor();
      });
    }
    final items = _paperItems;
    final answering = open && !handedIn;
    final (:pages, at: page) = _pages;
    // Handed in or closed there is nothing to find one's way through: all on one page.
    final paged = answering && pages.length > 1;
    final reviewing = _reviewing && canEdit && !gate;
    final here = {
      if (!reviewing)
        for (final i in paged ? pages[page] : items) i.id!,
    };
    final at = here.length == 1
        ? here.single
        : here.contains(_touched)
        ? _touched
        : null;
    if (at != _at) {
      _at = at;
      _activity?.active(at);
    }
    _runActivity();
    final questions = [
      for (final i in items) (answered: _input(i.id!).touched(i), marked: _marks.contains(i.id), onPage: here.contains(i.id)),
    ];
    final sections = [for (final i in items) i.section];
    final notice = KeyedSubtree(
      key: _errorKey,
      child: ErrorBanner(error: _error),
    );
    final offline = canEdit && !online ? Text(l10n.liveOfflineNotice, key: const ValueKey('offline'), textAlign: TextAlign.center) : null;
    final entry = ExamEntryScope.entryOf(context);
    final entryName = entry?.displayName.trim() ?? '';
    final account = ref.watch(authStateProvider);
    final name = entryName.isNotEmpty
        ? entryName
        : account is SignedIn
        ? (account.displayName.trim().isEmpty ? account.email : account.displayName.trim())
        : '';
    final studentNo = entry?.studentNo?.trim() ?? '';
    // A monitored paper whose questions show, also once handed in, does not print while [onPaper].
    final mine = account is SignedIn && account.userId == _draftUser;
    _blankPrint(monitorOn && onPaper && !gate && mine ? l10n.examPrintBlank : null);

    final outbox = Semantics(
      // Heard when it changes: pressing "hand in" without a connection is answered here.
      container: pending,
      liveRegion: pending,
      child: OutboxNotices(targetId: _aid, padding: const EdgeInsets.only(top: 8, bottom: 8)),
    );

    return PopScope(
      canPop: !reviewing,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && !_busy) _leaveReview();
      },
      child: ExamTextInput(
        child: ExamRoom(
          key: _room,
          active: answering,
          title: a.title,
          who: [name, studentNo].where((t) => t.isNotEmpty).join(' '),
          time: endsAt == null ? null : ExamTime(endsAt: endsAt, offsetMs: liveState.offsetMs, onDone: _timeUp),
          protection: gate
              ? null
              : (short) => ExamProtectionRow(
                  monitorOn: monitorOn,
                  fullscreen: fullscreen,
                  cover: a.exam?.coverOnBlur == true,
                  watermark: a.exam?.watermark == true,
                  short: short,
                ),
          draft: gate ? null : _drafts.status,
          questions: gate || covered ? null : questions,
          sections: sections,
          onQuestion: _goToQuestion,
          steps: reviewing
              // Nothing stands where the button to the review was: pressed twice, it must not hand in.
              ? ExamRoomSteps(
                  paged: false,
                  back: UButton.quiet(
                    key: const ValueKey('exam-review-back'),
                    onPressed: _busy ? null : _leaveReview,
                    label: Text(l10n.examReviewBack),
                  ),
                )
              : ExamRoomSteps(
                  paged: paged,
                  onPrevious: page > 0 ? () => _goTo(page - 1) : null,
                  onNext: page < pages.length - 1 ? () => _goTo(page + 1) : null,
                  finish: !canEdit || page < pages.length - 1
                      ? null
                      : UButton(
                          key: const ValueKey('exam-submit'),
                          focusNode: _reviewButton,
                          busy: sending,
                          // On its way, or waiting in the outbox: then the button sends it now instead of queuing a second copy.
                          onPressed: pending ? () => unawaited(_outbox.flush()) : _openReview,
                          label: Text(
                            sending
                                ? l10n.outboxSending
                                : pending
                                ? l10n.outboxRetryNow
                                : l10n.examReview,
                          ),
                        ),
                ),
          child: _copyGuard(
            monitorOn,
            ExamFullscreenCover(
              control: _full,
              focus: _focus,
              notice: owed ? outbox : null,
              // Over the view, not in it: it covers what is in sight and stays put as the paper scrolls.
              child: PaperWatermark(
                text: onPaper && a.exam?.watermark == true ? (studentNo.isNotEmpty ? studentNo : name) : null,
                child: SingleChildScrollView(
                  controller: _scroll,
                  padding: const EdgeInsets.all(16),
                  // The whole width scrolls, not only the paper in its middle.
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 640),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // SDD §22.68: FLAG_SECURE, the app-switcher cover and the native reports, only on a monitored paper
                          // while it can be answered (after the notice).
                          NativeExamGuard(active: monitoring),
                          // Waiting on this device comes before a receipt: that one is of another device's hand-in.
                          if (pending) outbox,
                          if (handedIn)
                            _receipt(
                              context,
                              zone: zone,
                              review: review,
                              open: open,
                              results: !showResult && !endedForMe && !pendingMakeup,
                              early: !showResult || sub?.totalScore == null,
                            ),
                          if (!answering && !handedIn) ...[
                            Text(a.title, textAlign: TextAlign.center, style: theme.textTheme.titleLarge),
                            const SizedBox(height: 8),
                          ],
                          if (!handedIn)
                            Wrap(
                              alignment: WrapAlignment.center,
                              spacing: 8,
                              runSpacing: 8,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                // Turning pages it would only be read again.
                                if (!reviewing && (!paged || page == 0))
                                  PaperTag(
                                    [
                                      // How many there were, also where none is shown any more.
                                      if (a.itemsPerStudent ?? a.itemCount ?? items.length case final n when n > 0) l10n.examKindCount(n),
                                      l10n.examTotalPoints(formatScore(a.totalPoints)),
                                    ].join(' · '),
                                    key: const ValueKey('exam-chip'),
                                  ),
                                if (open && myState == 'makeup') PaperTag(l10n.examMakeupTag, key: const ValueKey('exam-makeup-tag')),
                              ],
                            ),
                          // T-EXAM-14: the extension-included note, or on an untimed exam how long I may go on after the teacher ends it.
                          if (open && !handedIn && extraSec != null && extraSec > 0 && (myState == 'class' || myState == 'extended'))
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(
                                endsAt == null ? l10n.examExtraAfterEnd(_minutes(extraSec)) : l10n.examExtraIncluded(_minutes(extraSec)),
                                key: const ValueKey('exam-extra-note'),
                                textAlign: TextAlign.center,
                                style: theme.textTheme.bodyMedium,
                              ),
                            ),
                          if (!pending) outbox,
                          // The button that shows it is gone with the end of the time.
                          if (_busy && !canEdit)
                            Semantics(
                              container: true,
                              liveRegion: true,
                              child: Padding(
                                padding: const EdgeInsets.only(top: 8),
                                child: Text(l10n.outboxSending, key: const ValueKey('exam-sending'), textAlign: TextAlign.center),
                              ),
                            ),
                          if (pendingMakeup) _makeupCard(context, zone, makeupStartsAt),
                          if (endedForMe && !_busy && !pending) _timeUpCard(context, handedIn: handedIn, review: review),
                          if (_restored && canEdit && !reviewing)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Text(
                                l10n.examDraftRestored,
                                key: const ValueKey('exam-draft-restored'),
                                textAlign: TextAlign.center,
                                style: theme.textTheme.bodyMedium,
                              ),
                            ),
                          if (showResult && sub?.totalScore != null)
                            _resultCard(context, a: a, sub: sub!, review: review, handedIn: handedIn),
                          // SDD §22.58: what a correction did to my score, question by question.
                          if (showResult && review != 'score')
                            MyCorrectionsCard(courseId: widget.courseId, activityId: _aid, itemIds: [for (final i in items) i.id ?? '']),
                          if (gate)
                            _monitorGate(context, runNo, fullscreen: fullscreen)
                          else ...[
                            if (!withheld) const SizedBox(height: 16),
                            if (paged && !reviewing)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: ExamLanding(
                                  focus: _pageFocus,
                                  child: Text(
                                    l10n.examPageOf(page + 1, pages.length),
                                    key: const ValueKey('exam-page-label'),
                                    style: theme.textTheme.bodyMedium?.copyWith(color: context.appColors.inkSoft),
                                  ),
                                ),
                              ),
                            if (withheld) ...[
                              // The receipt says so itself.
                              if (!handedIn)
                                Padding(
                                  padding: const EdgeInsets.only(top: 16, bottom: 12),
                                  child: Text(
                                    l10n.examMyNoQuestions,
                                    key: const ValueKey('exam-no-questions'),
                                    textAlign: TextAlign.center,
                                    style: theme.textTheme.bodyMedium,
                                  ),
                                ),
                            ] else ...[
                              if (!canEdit && handedIn && items.isNotEmpty) ...[
                                const SizedBox(height: 8),
                                SectionHeading(l10n.examReceiptMyAnswers),
                                const SizedBox(height: 12),
                              ],
                              for (var i = 0; i < items.length; i++)
                                _item(
                                  context,
                                  i,
                                  items[i],
                                  heading: PartHeading.above(items, i, pageStart: paged && items[i].id == pages[page].first.id),
                                  shown: here.contains(items[i].id),
                                  canEdit: canEdit,
                                  showScore: showResult,
                                  showKey: showKey,
                                ),
                            ],
                            // On its way, or waiting here: what is said at the top holds, not "not handed in".
                            if (_busy || pending)
                              const SizedBox.shrink()
                            else if (!open && !handedIn && !showResult && !endedForMe && !pendingMakeup)
                              Text(
                                phase == 'closed' || settlingStatuses.contains(phase) ? l10n.examNotHandedIn : actStatusLabel(l10n, phase),
                                key: const ValueKey('exam-closed'),
                                textAlign: TextAlign.center,
                              )
                            else if (open && timeUp && !handedIn)
                              Text(l10n.err_live_errTimeUp, key: const ValueKey('exam-time-up'), textAlign: TextAlign.center),
                            if (reviewing)
                              ExamReview(
                                focus: _reviewFocus,
                                questions: questions,
                                sections: sections,
                                uploading: [
                                  for (final (i, item) in items.indexed)
                                    if (_uploads.contains(item.id)) i,
                                ],
                                onQuestion: _busy ? null : _goToQuestion,
                                message: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [notice, ?offline]),
                                handIn: UKeepClear(
                                  child: UWidePrimary(
                                    alignment: AlignmentDirectional.centerStart,
                                    child: UButton(
                                      key: const ValueKey('exam-hand-in'),
                                      busy: sending,
                                      // Offline still presses (D1): the paper goes into the outbox and out when the connection returns.
                                      onPressed: _submit,
                                      label: Text(
                                        sending
                                            ? l10n.outboxSending
                                            : pending
                                            ? l10n.outboxRetryNow
                                            : l10n.examSubmit,
                                      ),
                                    ),
                                  ),
                                ),
                              )
                            else
                              notice,
                            if (canEdit && !reviewing) ?offline,
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// When the results come, and what of them: [everything] is the sentence of an exam that shows it all.
  static String _resultsLater(AppLocalizations l10n, String review, String everything) => switch (review) {
    'paper' => l10n.examMyResultsScore,
    'score' => l10n.examMyResultsTotal,
    _ => everything,
  };

  /// [open]: others may still be writing. [results]: when they come is not said elsewhere on the page. [early]: the
  /// published score is not there yet.
  Widget _receipt(
    BuildContext context, {
    required CourseZone zone,
    required String review,
    required bool open,
    required bool results,
    required bool early,
  }) {
    final l10n = AppLocalizations.of(context);
    final a = _exam!;
    final at = _submission?.submittedAt;
    final items = _paperItems;
    final score = early ? _early : null;
    final showCount = review != 'score' && _mineRead && !_dirty;
    final answered = items.where((i) => _mine.containsKey(i.id)).length;
    final totalQuestions = a.itemsPerStudent ?? a.itemCount ?? items.length;
    return ExamReceipt(
      focus: _receiptFocus,
      heading: l10n.examStatusSubmitted,
      examTitle: a.title,
      rows: [
        if (at != null) (label: l10n.examReceiptSubmittedAt, value: zone.clockSeconds(at), note: zone.note(l10n, at)),
        if (showCount) (label: l10n.examReceiptAnswered, value: '$answered / ${items.length}', note: null),
        if (!showCount && totalQuestions > 0) (label: l10n.examEntryQuestions, value: '$totalQuestions', note: null),
        if (a.totalPoints != null)
          (label: l10n.examReceiptTotalPoints, value: l10n.examPointsValue(formatScore(a.totalPoints)), note: null)
        else if (showCount && totalQuestions > 0)
          (label: l10n.examEntryQuestions, value: '$totalQuestions', note: null),
      ],
      earlyLabel: score == null ? null : l10n.examReceiptEarlyScore,
      earlyScore: score == null ? null : examScoreOf(l10n, score.score, score.max),
      earlyPending: score != null && score.pendingItems > 0 ? l10n.examMyEarlyPending(score.pendingItems) : null,
      footer: [
        if (review == 'score') Text(l10n.examMyNoQuestions, key: const ValueKey('exam-no-questions')),
        if (_leftOut) Text(l10n.examReceiptPictureLeftOut, key: const ValueKey('exam-receipt-left-out')),
        if (results)
          open
              ? Text(_resultsLater(l10n, review, l10n.examReceiptResults))
              : Text(_resultsLater(l10n, review, l10n.examAwaitReveal), key: const ValueKey('exam-closed')),
        if (open) Text(l10n.examSubmitFinal),
      ],
    );
  }

  /// Published score card: same paper surface as the receipt so the two never compete.
  Widget _resultCard(
    BuildContext context, {
    required Activity a,
    required MySubmission sub,
    required String review,
    required bool handedIn,
  }) {
    final l10n = AppLocalizations.of(context);
    final c = context.appColors;
    final text = Theme.of(context).textTheme;
    return UCard(
      key: const ValueKey('exam-result'),
      margin: EdgeInsets.only(top: handedIn ? AppSpacing.md : AppSpacing.lg),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l10n.examMyScore, style: text.labelLarge?.copyWith(color: c.muted)),
          const SizedBox(height: AppSpacing.xs),
          Text(
            examScoreOf(l10n, sub.totalScore, a.totalPoints),
            key: const ValueKey('exam-total-score'),
            style: text.headlineMedium?.numerals,
          ),
          if (review != 'score') ...[
            const SizedBox(height: AppSpacing.xs),
            Text(
              l10n.examScoreBreakdown(formatScore(sub.autoScore ?? 0), formatScore(sub.manualScore ?? 0)),
              style: text.bodyMedium?.copyWith(color: c.inkSoft),
            ),
          ],
        ],
      ),
    );
  }

  static int _minutes(int sec) => (sec / 60).ceil();

  /// T-EXAM-14: my make-up has not begun — when it does (no paper, no countdown before then).
  Widget _makeupCard(BuildContext context, CourseZone zone, int startsAt) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return UCard(
      key: const ValueKey('exam-makeup-pending'),
      margin: const EdgeInsets.only(top: 16),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(AppIcons.calendarClock, size: 20, color: theme.colorScheme.primary),
              const SizedBox(width: 8),
              Expanded(child: Text(l10n.examMakeupTitle, style: theme.textTheme.titleMedium)),
            ],
          ),
          const SizedBox(height: 8),
          Text(l10n.examMakeupStartsAt(zone.text(l10n, startsAt)), key: const ValueKey('exam-makeup-starts')),
          const SizedBox(height: 4),
          Text(l10n.examMakeupHint, style: theme.textTheme.bodyMedium),
        ],
      ),
    );
  }

  /// T-EXAM-14: my time is over (not an error): others may still be writing; results come later.
  Widget _timeUpCard(BuildContext context, {required bool handedIn, required String review}) {
    final l10n = AppLocalizations.of(context);
    final c = context.appColors;
    final text = Theme.of(context).textTheme;
    return UCard(
      key: const ValueKey('exam-time-up-card'),
      margin: EdgeInsets.only(top: handedIn ? AppSpacing.md : AppSpacing.lg),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(AppIcons.clock, size: AppIconSize.md, color: c.inkSoft),
              const SizedBox(width: AppSpacing.sm),
              Expanded(child: Text(l10n.examTimeUpTitle, style: text.titleMedium)),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            handedIn ? _resultsLater(l10n, review, l10n.examAwaitReveal) : l10n.examTimeUpNotHandedIn,
            style: text.bodyMedium?.copyWith(color: c.inkSoft),
          ),
        ],
      ),
    );
  }

  /// A monitored paper cannot be selected, on whatever page it shows; the fields for the answers are not touched by it.
  Widget _copyGuard(bool on, Widget paper) => on ? SelectionContainer.disabled(child: paper) : paper;

  /// T-EXAM-11: before the paper shows, what proctoring records; accepting starts it (and the paper, in full screen on
  /// the Web when the exam asks for it: the tap is what lets the browser enter it).
  Widget _monitorGate(BuildContext context, int runNo, {required bool fullscreen}) {
    final l10n = AppLocalizations.of(context);
    return UCard(
      key: const ValueKey('exam-monitor-gate'),
      margin: const EdgeInsets.only(top: 16),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ExamMonitorNotice(fullscreen: fullscreen, cover: _exam?.exam?.coverOnBlur == true, watermark: _exam?.exam?.watermark == true),
          const SizedBox(height: 12),
          UWidePrimary(
            alignment: AlignmentDirectional.centerStart,
            child: UButton(
              key: const ValueKey('exam-monitor-accept'),
              onPressed: () {
                if (fullscreen && !ref.read(examOnlySessionProvider)) unawaited(ref.read(examBrowserProvider)?.enter());
                final who = '$_userId:$runNo';
                setState(() => _acked = who);
                unawaited(ref.read(examMonitorStoreProvider).acknowledge(_aid, _userId, runNo));
              },
              icon: AppIcons.chevronRight,
              label: Text(l10n.examMonitorGateAccept),
            ),
          ),
        ],
      ),
    );
  }
}

class _ExamOptionTile extends StatelessWidget {
  const _ExamOptionTile({
    super.key,
    required this.caption,
    required this.option,
    required this.multi,
    required this.selected,
    required this.showCorrect,
    required this.onTap,
  });

  /// "A. text", or "A" alone when the text only repeats the letter.
  final String caption;
  final ActivityOption option;
  final bool multi;
  final bool selected;
  final bool showCorrect;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final correct = showCorrect && option.isCorrect == true;
    // Handed in / closed: only the choice made keeps its mark; the others recede, so nothing looks tappable.
    final readOnly = onTap == null && !selected;
    final row = URow(
      onTap: onTap,
      dense: onTap == null,
      leading: Icon(
        multi ? (selected ? AppIcons.squareCheck : AppIcons.square) : (selected ? AppIcons.circleDot : AppIcons.circle),
        color: selected ? c.accent : (readOnly ? c.muted : null),
      ),
      title: DefaultTextStyle.merge(
        style: TextStyle(color: readOnly && !correct ? c.inkSoft : null),
        child: option.mediaFileId == null
            ? MathText(caption)
            : Row(
                children: [
                  Flexible(child: MathText(caption)),
                  const SizedBox(width: 8),
                  MediaImage(fileId: option.mediaFileId!, height: 48),
                ],
              ),
      ),
      trailing: correct ? Icon(AppIcons.circleCheck, color: c.success) : null,
    );
    // One node for a screen reader: the text, and whether it is chosen (as in a live question).
    return MergeSemantics(
      child: Semantics(
        container: true,
        inMutuallyExclusiveGroup: multi ? null : true,
        checked: selected,
        child: onTap == null && !selected && !correct
            ? Padding(
                padding: EdgeInsets.symmetric(horizontal: context.ui.lineWidth, vertical: 2),
                child: row,
              )
            : UCard(
                margin: const EdgeInsets.symmetric(vertical: 4),
                color: selected ? c.accentSoft : (onTap == null ? c.paper : null),
                child: row,
              ),
      ),
    );
  }
}
