import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../core/auth/auth_state.dart';
import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/lock_screen/lock_screen_questions.dart';
import '../../core/platform/keep_awake.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/realtime/live_state.dart';
import '../../core/routing/routes.dart';
import '../../core/theme/app_icons.dart';
import '../../core/theme/class_time.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_card.dart';
import '../../shared/math/math_text.dart';
import '../../shared/paper/paper.dart';
import '../../shared/ui/ui.dart';
import '../../shared/uploads/upload_policy.dart';
import '../../shared/widgets/countdown.dart';
import '../../shared/widgets/empty_view.dart';
import '../../shared/widgets/error_view.dart';
import '../../shared/widgets/submitted_receipt.dart';
import '../activities/activities_repository.dart';
import '../activities/activity_labels.dart';
import '../activities/activity_models.dart';
import '../activities/image_upload_field.dart';
import '../activities/item_sections.dart';
import '../activities/media_image.dart';
import '../attendance/attendance_labels.dart' show clockTime;
import '../attendance/check_in_page.dart' show onlineProvider;
import '../attendance/live_banner.dart';
import '../courses/courses_repository.dart' show courseProvider;
import '../exam/draft_controller.dart';
import '../exam/exam_answer_view.dart';
import '../exam/exam_draft_store.dart';
import '../exam/exam_entry.dart';
import '../exam/exam_head.dart';
import '../exam/exam_list.dart';
import '../learning/calibration_dialog.dart';
import '../learning/student_rounds.dart';
import '../outbox/outbox.dart';
import '../outbox/outbox_notices.dart';
import '../peer/student_peer_view.dart';
import '../question_types/hotspot.dart';
import '../question_types/hotspot_view.dart';
import '../question_types/item_types.dart';
import '../question_types/numeric.dart';
import '../question_types/numeric_answer.dart';
import '../question_types/ordering_answer.dart';
import '../question_types/update_needed.dart';
import '../seb/seb_gate.dart';
import 'class_feedback.dart';
import 'pulse.dart';
import 'qa_wall.dart';
import 'vote_bars.dart';

/// Retry delays for network / 5xx failures, same Idempotency-Key every time (SDD §16.8).
const answerRetryDelays = [Duration(seconds: 1), Duration(seconds: 2), Duration(seconds: 4)];

/// Student "live" tab (S-LIVE-01): the question being played, pushed over the socket. Keeps showing the
/// last one after it ends so the student sees their answer and, once revealed, the result.
/// The server's limit on a reason (SDD §22.54.3).
const reasonMaxChars = 30;

class StudentLivePage extends ConsumerStatefulWidget {
  const StudentLivePage({super.key, required this.courseId});
  final String courseId;

  @override
  ConsumerState<StudentLivePage> createState() => _StudentLivePageState();
}

class _StudentLivePageState extends ConsumerState<StudentLivePage> {
  String? _last;
  final _examsKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    // Pilot: an open question the student has not answered also shows on the lock screen, so leaving the app (or
    // locking the phone) does not lose it; it goes when they answer or it closes.
    if (lockScreenQuestionEnabled) {
      ref.listenManual<LiveState>(liveProvider(widget.courseId), (_, next) {
        final title = ref.read(courseProvider(widget.courseId)).value?.title ?? '';
        unawaited(ref.read(lockScreenQuestionsProvider).sync(widget.courseId, next, courseTitle: title));
      }, fireImmediately: true);
    }
  }

  /// Peer reviews seen live (M5-F05), so the view stays a peer view after the DO lets go.
  final Set<String> _peer = {};

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final live = ref.watch(liveProvider(widget.courseId));
    // Exams have their own page: here they are cards, so a quiz opened during an exam (or a second exam) never
    // takes another one's place.
    final exams = [
      for (final a in live.activities.values)
        if (a.kind == 'exam' && a.isOpen) a,
    ];
    final others = {
      for (final e in live.activities.entries)
        if (e.value.kind != 'exam') e.key: e.value,
    };
    String? current;
    for (final a in others.values) {
      if (a.isOpen) {
        current = a.id;
        break;
      }
    }
    // A question that just settled stays with the key, counts and my marks its settlement brought, where the course keeps
    // closed activities for students and nothing in it needs REST.
    final done = live.settled[_last];
    final history = ref.watch(courseProvider(widget.courseId)).value?.studentHistoryEnabled ?? false;
    final kept = done != null && history && !done.needsRest && done.kind != 'peer';
    current ??= others.containsKey(_last) || kept ? _last : (others.isEmpty ? null : others.keys.first);
    _last = current;
    if (live.activities[current]?.kind == 'peer') _peer.add(current!);
    if (ClassFocus.maybeOf(context) != null) return _inClass(live, current);
    return UHeadBody(
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LiveBanner(courseId: widget.courseId, state: live),
          if (live.pendingCheckIn != null) _CheckInPrompt(courseId: widget.courseId),
          OutboxNotices(courseId: widget.courseId, padding: const EdgeInsets.fromLTRB(16, 8, 16, 0)),
          _exams(openOnly: live.activities[current]?.isOpen ?? false),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: current == null
                ? (!live.synced
                      ? const ULoading()
                      : exams.isEmpty
                      ? EmptyView(
                          key: const ValueKey('no-open-activity'),
                          icon: AppIcons.fileQuestionMark,
                          kind: EmptyKind.ended,
                          message: l10n.liveNoneOpen,
                        )
                      : const SizedBox.shrink())
                : _peer.contains(current)
                ? StudentPeerView(key: ValueKey('peer-$current'), courseId: widget.courseId, activityId: current)
                : live.activities[current]?.sebLocked ?? false
                // Requires Safe Exam Browser: outside it, the "open in SEB" screen instead of an empty question.
                ? SebGate(
                    key: ValueKey('seb-$current'),
                    activityId: current,
                    child: StudentActivityView(key: ValueKey('answer-$current'), courseId: widget.courseId, activityId: current),
                  )
                : StudentActivityView(key: ValueKey('answer-$current'), courseId: widget.courseId, activityId: current),
          ),
          StudentPulseCard(courseId: widget.courseId),
          StudentQaBar(courseId: widget.courseId),
          StudentFeedbackBar(courseId: widget.courseId),
        ],
      ),
    );
  }

  /// One and the same list through a question and after it: a list built anew would be read again, by the whole class at
  /// once.
  Widget _exams({required bool openOnly}) => TodayExams(key: _examsKey, courseId: widget.courseId, openOnly: openOnly);

  /// The class's question has the whole screen ([ClassPage]); exams running beside it are on their own tab.
  Widget _inClass(LiveState live, String? current) {
    final l10n = AppLocalizations.of(context);
    final notices = [
      LiveBanner(courseId: widget.courseId, state: live),
      if (live.pendingCheckIn != null) _CheckInPrompt(courseId: widget.courseId),
      _exams(openOnly: true),
      OutboxNotices(courseId: widget.courseId, padding: const EdgeInsets.fromLTRB(20, 8, 20, 0)),
    ];
    if (current != null && !_peer.contains(current) && !(live.activities[current]?.sebLocked ?? false)) {
      return StudentActivityView(key: ValueKey('answer-$current'), courseId: widget.courseId, activityId: current, notices: notices);
    }
    return ClassPage.around(
      whole: UHeadBody(
        head: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: notices),
        body: current == null
            ? (live.synced
                  ? EmptyView(
                      key: const ValueKey('no-open-activity'),
                      icon: AppIcons.fileQuestionMark,
                      kind: EmptyKind.ended,
                      message: l10n.liveNoneOpen,
                    )
                  : const ULoading())
            : _peer.contains(current)
            ? StudentPeerView(key: ValueKey('peer-$current'), courseId: widget.courseId, activityId: current)
            : SebGate(
                key: ValueKey('seb-$current'),
                activityId: current,
                child: StudentActivityView(key: ValueKey('answer-$current'), courseId: widget.courseId, activityId: current),
              ),
      ),
    );
  }
}

/// The question wall and "I am lost", behind the hand on a class page.
Future<void> _openClassTools(BuildContext context, String courseId) => showUSheet<void>(
  context: context,
  builder: (context) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        StudentQaBar(courseId: courseId),
        StudentFeedbackBar(courseId: courseId),
      ],
    ),
  ),
);

/// The answer being composed for one item.
class _ItemInput {
  final Set<String> chosen = {};
  final TextEditingController text = TextEditingController();
  final TextEditingController note = TextEditingController();
  String? fileId;

  /// P1-5: where the picture was tapped.
  TapPoint? point;

  /// P1-31: the cards as sorted (null until one is moved) and the step least sure about.
  List<String>? order;
  String? unsure;

  /// T-QST-13: "Other" is chosen on a single-choice item; [otherText] holds the student's own answer.
  bool other = false;
  final TextEditingController otherText = TextEditingController();

  void clear() {
    chosen.clear();
    text.clear();
    note.clear();
    fileId = null;
    point = null;
    order = null;
    unsure = null;
    other = false;
    otherText.clear();
  }

  void fill(Answer a) {
    chosen
      ..clear()
      ..addAll(a.options);
    if (a.text != null) text.text = a.text!;
    note.text = a.note ?? '';
    fileId = a.fileId;
    point = a.point;
    order = a.order;
    unsure = a.unsure;
    if (a.number case final n?) text.text = formatNumber(n);
    other = a.isOther;
    otherText.text = a.other ?? '';
  }

  Answer answerFor(ActivityItem item) {
    if (item.isHotspot) return Answer(point: point);
    if (item.isNumeric) return Answer(number: parseNumber(text.text));
    if (item.isOrdering) return Answer(order: order, unsure: unsure);
    if (item.isImage) {
      final n = note.text.trim();
      return Answer(fileId: fileId, note: n.isEmpty ? null : n);
    }
    if (item.type == 'text') return Answer(text: text.text.trim());
    if (item.type == 'single' && item.allowOther && other) return Answer(other: otherText.text.trim());
    return Answer(options: chosen.toList()..sort());
  }

  /// Something was entered (a set sends only these items).
  bool touched(ActivityItem item) {
    if (item.isHotspot) return point != null;
    if (item.isNumeric) return text.text.trim().isNotEmpty;
    if (item.isOrdering) return order != null;
    return item.isImage ? fileId != null : (item.type == 'text' ? text.text.trim().isNotEmpty : chosen.isNotEmpty || other);
  }

  bool valid(ActivityItem item) {
    final max = item.maxChars ?? 1000;
    if (item.isUnsupported) return false;
    if (item.isHotspot) return point != null;
    if (item.isNumeric) return parseNumber(text.text) != null;
    if (item.isOrdering) return order != null;
    if (item.isImage) return fileId != null && note.text.trim().runes.length <= max;
    if (item.type == 'text') return text.text.trim().isNotEmpty && text.text.trim().runes.length <= max;
    if (item.type == 'single' && item.allowOther && other) {
      final t = otherText.text.trim();
      return t.isNotEmpty && t.runes.length <= otherTextMaxChars;
    }
    return item.type == 'single' ? chosen.length == 1 : chosen.isNotEmpty;
  }

  void dispose() {
    text.dispose();
    note.dispose();
    otherText.dispose();
  }
}

/// Keys of the first item stay unprefixed (a plain question has only that one); later items get `item{i}-`.
String _k(int i, String name) => i == 0 ? name : 'item$i-$name';

String _hourMinute(int ms) {
  final t = DateTime.fromMillisecondsSinceEpoch(ms);
  return '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
}

/// T-QST-13: longest "Other" answer (POLICY.OTHER_TEXT_MAX_CHARS).
const otherTextMaxChars = 200;

/// S-LIVE-02–10 for one activity: single / multi / text / image answers (S-LIVE-07), a whole question set
/// submitted at once (T-QST-11), group answering with the group's shared answer (S-LIVE-08), countdown,
/// "answered", revise when allowed, the anonymity notice and, after reveal, the key and the class
/// distribution (S-LIVE-09, also from the history). Works from the live state while the activity is
/// played and from REST afterwards.
class StudentActivityView extends ConsumerStatefulWidget {
  const StudentActivityView({super.key, required this.courseId, required this.activityId, this.notices = const []});
  final String courseId;
  final String activityId;

  /// On a class page, under its head: what went wrong or cannot wait.
  final List<Widget> notices;

  @override
  ConsumerState<StudentActivityView> createState() => _StudentActivityViewState();
}

class _StudentActivityViewState extends ConsumerState<StudentActivityView> {
  final Map<String, _ItemInput> _inputs = {};

  /// REST copy, used once the DO no longer holds the activity.
  Activity? _rest;

  /// The live copy as it settled (key, counts and my marks came with the settlement), used instead of [_rest].
  LiveActivity? _settledLive;
  bool _restFailed = false;
  ActivityStats? _restStats;

  /// My (group's) accepted answers by item (from my-response or the last successful submit).
  final Map<String, MyAnswer> _mine = {};

  /// Group activities: my group from my-response / REST (the snapshot carries it too).
  MyGroup? _myGroup;
  bool _groupKnown = false;
  bool _editing = false;

  /// On a class page, after sending: the question is shown again.
  bool _reading = false;
  bool _busy = false;
  Object? _error;

  /// Item ids in the order of the last set submission (maps `answers.N.*` field errors back).
  List<String> _sentItems = const [];

  /// One key per answer attempt, reused on every retry; a changed answer gets a new one.
  String? _key;

  /// The first read of my answers: an exam's own view takes it over with [_rest] instead of reading both again.
  Future<MyResponse>? _mineRead;

  /// Seen as a scored exam once (M5-F04): stays on the exam paper through settling.
  bool _isExam = false;

  /// The run and deadline as the last build had them, and the run whose local draft was already read.
  int _runNo = 1;
  int? _endsAt;
  int? _draftRun;
  List<ActivityItem> _items = const [];

  /// SDD §22.49: how sure I am of the answer being composed.
  String? _confidence;

  /// SDD §22.54.3: why, in one line (optional).
  final _reason = TextEditingController();

  /// My second vote is in (the live state says so too, once it hears).
  bool _revoted = false;

  /// The local draft of what is typed (debounced; flushed on leaving, backgrounding and before a send).
  late final DraftController _drafts;

  /// The receipt and the outbox notice sit at the top; a send from the bottom scrolls back to them (D2).
  final _scroll = ScrollController();
  late final String _draftUser;

  String get _aid => widget.activityId;
  ActivitiesRepository get _repo => ref.read(activitiesRepositoryProvider);
  Outbox get _outbox => ref.read(outboxProvider.notifier);
  String get _userId => switch (ref.read(authStateProvider)) {
    SignedIn(:final userId) => userId,
    _ => '',
  };

  _ItemInput _input(String itemId) => _inputs.putIfAbsent(itemId, _ItemInput.new);

  @override
  void initState() {
    super.initState();
    _draftUser = _userId; // `ref` is gone by dispose(), where the pending change is still written
    _drafts = DraftController(store: ref.read(examDraftStoreProvider), userId: _draftUser, activityId: _aid, snapshot: _draftSnapshot);
    final state = ref.read(liveProvider(widget.courseId));
    _settledLive = _usable(state.settled[_aid]);
    final live = state.activities[_aid] ?? _settledLive;
    // An exam reads its paper in its own view; anything else that is SEB-locked reads its questions here.
    if (live == null || (live.needsRest && !live.isExam)) _fetchRest();
    if (live == null || live.mine.isNotEmpty || live.revealed || live.isGroup || live.submissionRev > 0) _fetchMine();
    // After the key shows, the counts come pushed (stats.update) to a connected page.
    if ((live?.revealed ?? false) && live!.stats == null) _fetchStats();
  }

  @override
  void dispose() {
    _scroll.dispose();
    _drafts.dispose(); // before the inputs go: a pending change is read and written now
    for (final i in _inputs.values) {
      i.dispose();
    }
    _reason.dispose();
    super.dispose();
  }

  /// An exam that shows no question any more: nothing read of it here stays either.
  void _forgetPaper() {
    _rest = null;
    _mineRead = null;
    _mine.clear();
    for (final i in _inputs.values) {
      i.clear();
    }
  }

  Future<void> _fetchRest() async {
    try {
      final a = await _repo.get(_aid);
      if (!mounted) return;
      setState(() {
        _rest = a;
        if (a.hasMyGroup) {
          _myGroup = a.myGroup;
          _groupKnown = true;
        }
      });
      if (a.revealed && !a.isExam) await _fetchStats();
    } on Object {
      if (mounted) setState(() => _restFailed = true);
    }
  }

  Future<void> _fetchMine() async {
    try {
      final res = await (_mineRead = _repo.myResponse(_aid));
      if (!mounted) return;
      setState(() {
        if (res.answerMode == 'group') {
          _myGroup = res.group;
          _groupKnown = true;
        }
        if (res.results.isEmpty) return;
        for (final r in res.results) {
          _mine[r.itemId] = r;
          if (!_editing) {
            _input(r.itemId).fill(r.answer);
            _confidence ??= r.confidence;
            if (_reason.text.isEmpty) _reason.text = r.reason ?? '';
          }
        }
      });
    } on Object {
      // The "answered" flag from the live state still shows.
    }
  }

  Future<void> _fetchStats() async {
    try {
      final s = await _repo.stats(_aid);
      if (mounted) setState(() => _restStats = s);
    } on Object {
      // Distribution is optional.
    }
  }

  /// Settled, or the key revealed: every student hears it at once, so what the push can't carry is read again,
  /// spread over the class (spreadFetch).
  void _afterClassWide({bool rest = false}) {
    spreadFetch(() {
      if (!mounted) return;
      if (rest) _fetchRest();
      _fetchMine();
    });
  }

  /// A settled copy this page can show as it is: the course keeps closed activities for students (else they leave
  /// the page) and nothing in it needs REST. An exam settles bare and reads its own result.
  LiveActivity? _usable(LiveActivity? done) {
    final history = ref.read(courseProvider(widget.courseId)).value?.studentHistoryEnabled;
    return done != null && history == true && !done.needsRest && !done.isExam ? done : null;
  }

  /// The push marks my answers once the key shows (`my_correct`), so my-response is read again only for an answer this
  /// page doesn't hold yet (sent from another device or by a group mate).
  void _markOrFetch(LiveActivity a) {
    final marks = a.myCorrect;
    if (marks == null) {
      // Nothing of mine to mark: not answered, so no key either.
      if (_mine.isNotEmpty || a.mine.isNotEmpty || a.submissionRev > 0) _afterClassWide();
      return;
    }
    setState(() {
      for (final e in marks.entries) {
        if (_mine[e.key] case final m?) _mine[e.key] = m.marked(e.value);
      }
    });
    if (marks.keys.any((id) => !_mine.containsKey(id))) _afterClassWide();
  }

  /// Nothing can be sent any more: the inputs show what the server has, not a change that was never sent.
  void _showSent() {
    _editing = false;
    for (final e in _inputs.entries) {
      final sent = _mine[e.key];
      sent == null ? e.value.clear() : e.value.fill(sent.answer);
    }
  }

  void _onLive(LiveActivity? prev, LiveActivity? next) {
    if (prev != null && prev.isOpen && !(next?.isOpen ?? false) && !_isExam && !_busy) {
      // A send still waiting in the outbox keeps its answer on screen: it may yet be accepted.
      if (!(ref.read(outboxProvider)[_aid]?.pending ?? false)) {
        setState(_showSent);
        if (_mine.isEmpty && (prev.mine.isNotEmpty || prev.submissionRev > 0)) unawaited(_fetchMine());
      }
    }
    if (next == null) {
      if (prev == null) return;
      final done = _usable(ref.read(liveProvider(widget.courseId)).settled[_aid]);
      if (done != null) {
        setState(() => _settledLive = done);
        if (done.revealed) _markOrFetch(done);
        return;
      }
      if (!prev.isExam && ref.read(courseProvider(widget.courseId)).value?.studentHistoryEnabled == false) {
        // Closed activities are hidden from students here: REST would answer 404.
        setState(() {
          _rest = null;
          _restFailed = true;
        });
        return;
      }
      _afterClassWide(rest: true);
      return;
    }
    if (_settledLive != null) setState(() => _settledLive = null);
    // The push does not carry my questions, so a change (opened, key revealed, new run) is read over REST.
    if (next.needsRest && !next.isExam && (prev == null || !identical(next.items, prev.items) || next.runNo != prev.runNo)) {
      _fetchRest();
    }
    if (next.revealed && !(prev?.revealed ?? false)) {
      _markOrFetch(next); // is_correct appears only after reveal
    } else if (next.revealed && prev != null && !identical(next.items, prev.items)) {
      // The teacher changed a quick question's key after revealing: the marks changed too.
      _markOrFetch(next);
    }
    if (next.discussionEndsAt != null && prev != null && prev.discussionEndsAt == null) {
      // Peer instruction: the second vote is a new request, with a new "how sure".
      setState(() {
        _editing = false;
        _revoted = false;
        _confidence = null;
        _reason.clear();
        _key = null;
        _error = null;
      });
    }
    if (prev != null && next.runNo != prev.runNo) {
      // Reset (T-LIVE-13): a new run starts unanswered.
      unawaited(_outbox.discard(_aid));
      unawaited(_drafts.clear());
      setState(() {
        _confidence = null;
        _reason.clear();
        _revoted = false;
        _mine.clear();
        for (final i in _inputs.values) {
          i.clear();
        }
        _editing = false;
      });
      return;
    }
    if (_busy) return;
    // Answered on another device, or by a group mate (S-LIVE-08).
    final newer = next.mine.entries.any((e) => (_mine[e.key]?.rev ?? 0) < e.value);
    if (newer || next.submissionRev > (prev?.submissionRev ?? 0)) _fetchMine();
  }

  /// Written down, then sent with retries on network / 5xx failures, same Idempotency-Key every time (SDD §16.8).
  /// When the server cannot be reached it goes on in the background (SDD §22.47).
  void _scrollToReceipt() {
    if (!_scroll.hasClients) return;
    final reduce = MediaQuery.disableAnimationsOf(context);
    unawaited(_scroll.animateTo(0, duration: reduce ? Duration.zero : const Duration(milliseconds: 250), curve: Curves.easeOut));
  }

  Future<void> _send(
    SendKind kind,
    Map<String, Answer> answers,
    void Function(Object receipt) accepted, {
    String? confidence,
    String? reason,
    bool secondVote = false,
  }) async {
    unawaited(_drafts.flush()); // the local copy first: it is what survives a refused or lost send
    setState(() {
      _busy = true;
      _error = null;
    });
    final key = _key ??= const Uuid().v7();
    try {
      final r = await _outbox.send(
        PendingSend(
          kind: kind,
          targetId: _aid,
          courseId: widget.courseId,
          userId: _userId,
          key: key,
          runNo: _runNo,
          answers: answers,
          confidence: confidence,
          reason: reason,
          secondVote: secondVote,
          pressedAt: ref.read(liveProvider(widget.courseId)).serverNow(),
          savedAt: DateTime.now().millisecondsSinceEpoch,
          endsAt: _endsAt,
        ),
        // Known offline: queue at once instead of spending the retry delays proving it (D1).
        retryDelays: (ref.read(onlineProvider).value ?? true) ? answerRetryDelays : const [],
      );
      if (!mounted) return;
      // Queued (null) or accepted: either way the notice / receipt at the top is the answer to "did it go?".
      _scrollToReceipt();
      if (r == null) return;
      setState(() {
        accepted(r);
        _editing = false;
        _key = null;
      });
    } on AppError catch (e) {
      if (!mounted) return;
      setState(() => _error = e);
      if (e.code == 'live.errAlreadyAnswered') {
        _key = null;
        setState(() => _revoted = true);
        await _fetchMine();
      }
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submitOne(ActivityItem item, {required bool askConfidence, required bool askReason}) {
    final answer = _input(item.id!).answerFor(item);
    final confidence = askConfidence ? _confidence : null;
    // The server counts code points; the field counts what the reader sees, so trim here too.
    final typed = String.fromCharCodes(_reason.text.trim().runes.take(reasonMaxChars));
    final reason = askReason && typed.isNotEmpty ? typed : null;
    final second = ref.read(liveProvider(widget.courseId)).activities[_aid]?.discussionEndsAt != null;
    _sentItems = [item.id!];
    return _send(SendKind.answer, {item.id!: answer}, confidence: confidence, reason: reason, secondVote: second, (r) {
      r as AnswerReceipt;
      if (second) _revoted = true;
      _mine[item.id!] = MyAnswer(
        itemId: item.id!,
        answer: answer,
        rev: r.rev,
        submittedAt: r.acceptedAt,
        confidence: confidence,
        reason: reason,
      );
    });
  }

  /// T-QST-11: every item with an answer in one submission.
  Future<void> _submitSet(List<ActivityItem> items) {
    final answers = <String, Answer>{
      for (final i in items)
        if (_input(i.id!).touched(i)) i.id!: _input(i.id!).answerFor(i),
    };
    _sentItems = answers.keys.toList();
    return _send(SendKind.set, answers, (r) {
      r as SubmissionReceipt;
      for (final e in answers.entries) {
        _mine[e.key] = MyAnswer(itemId: e.key, answer: e.value, rev: r.answers[e.key] ?? r.rev, submittedAt: r.acceptedAt);
      }
    });
  }

  void _changed(VoidCallback f) {
    setState(() {
      f();
      _key = null; // a different answer is a different request (body hash)
      _error = null;
    });
    unawaited(_outbox.discard(_aid));
    _saveDraft();
  }

  /// What is typed is kept on this device until it is accepted, so a reload does not lose it.
  void _saveDraft() => _drafts.changed();

  ExamDraft? _draftSnapshot() => ExamDraft(
    userId: _draftUser,
    runNo: _runNo,
    savedAt: DateTime.now().millisecondsSinceEpoch,
    answers: {
      for (final i in _items)
        if (_input(i.id!).touched(i)) i.id!: _input(i.id!).answerFor(i),
    },
  );

  Future<void> _restoreDraft(int runNo) async {
    final draft = await ref.read(examDraftStoreProvider).load(_userId, _aid);
    if (!mounted || draft == null || draft.userId != _userId || draft.runNo != runNo) return;
    setState(() {
      for (final i in _items) {
        final saved = draft.answers[i.id];
        // Never over what the server has, or over what was typed meanwhile.
        if (saved != null && _mine[i.id] == null && !_input(i.id!).touched(i)) _input(i.id!).fill(saved);
      }
    });
  }

  /// A send that went on in the background was settled.
  void _onSent(SendState? prev, SendState? next) {
    if (next == null || next == SendState.waiting || next == SendState.sending) return;
    // Settled in the background: the notice at the top must not sit unseen below a long set (D2).
    if (mounted) _scrollToReceipt();
    setState(() {
      _key = null;
      if (next == SendState.delivered) _editing = false;
    });
    _fetchMine();
  }

  /// Field message for [itemId] from a `live.errInvalidAnswer` (`answer…` / `answers.N.answer…`).
  String? _fieldError(AppLocalizations l10n, String itemId, bool isSet) {
    final e = _error;
    if (e is! AppError || e.fields.isEmpty) return null;
    final n = _sentItems.indexOf(itemId);
    if (n < 0) return null;
    final prefix = isSet ? 'answers.$n.' : '';
    for (final f in e.fields.entries) {
      if (f.key.startsWith('${prefix}answer')) return ErrorCodeMapper.field(l10n, f.value);
    }
    return null;
  }

  Widget _itemView(
    BuildContext context, {
    required int index,
    required ActivityItem item,
    required bool isSet,
    required bool canEdit,
    required bool revealed,
    required ItemStats? itemStats,
    bool inClass = false,
  }) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final input = _input(item.id!);
    final mine = _mine[item.id];
    final mineOptions = mine?.answer.options.toSet() ?? const <String>{};
    final fieldError = _fieldError(l10n, item.id!, isSet);
    return Column(
      key: ValueKey('answer-item-$index'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (isSet)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text([l10n.actItemNo(index + 1), actTypeLabel(l10n, item.type)].join(' · '), style: theme.textTheme.labelLarge),
          ),
        if (inClass)
          // Out of the panels' edge: the page's own text stands a little further in.
          ClassTitle(
            item.prompt,
            textKey: ValueKey(_k(index, 'answer-prompt')),
            question: true,
            // A picture needs the room, and the options are to be seen with it.
            largest: isSet || (item.mediaFileId != null && !item.isHotspot) ? 22 : 33,
            side: AppSpacing.xs,
          )
        else
          MathText(item.prompt, textKey: ValueKey(_k(index, 'answer-prompt')), style: theme.textTheme.titleMedium),
        // A hotspot's picture is where the answer goes (below).
        if (item.mediaFileId != null && !item.isHotspot) ...[
          SizedBox(height: inClass ? 16 : 8),
          if (inClass)
            ClipRRect(
              borderRadius: BorderRadius.circular(ClassMetrics.panel),
              // White, as the paper most diagrams are drawn on.
              child: ColoredBox(
                color: context.appColors.ink,
                child: MediaImage(fileId: item.mediaFileId!, wide: true, height: (MediaQuery.sizeOf(context).height * 0.2).clamp(120, 220)),
              ),
            )
          else
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: MediaImage(fileId: item.mediaFileId!),
            ),
        ],
        SizedBox(height: inClass ? ClassMetrics.underQuestion : 12),
        if (item.isUnsupported)
          const UpdateNeeded()
        else if (item.isNumeric)
          NumericAnswer(
            fieldKey: ValueKey(_k(index, 'answer-number')),
            controller: input.text,
            enabled: canEdit && !_busy,
            expected: revealed ? item.expected : null,
            error: fieldError,
            onChanged: () => _changed(() {}),
          )
        else if (item.isOrdering)
          OrderingAnswer(
            key: ValueKey(_k(index, 'answer-order')),
            cards: item.cards,
            order: canEdit ? input.order : mine?.answer.order,
            unsure: canEdit ? input.unsure : mine?.answer.unsure,
            correct: revealed ? item.ordering : null,
            error: fieldError,
            onChanged: canEdit && !_busy
                ? (order, unsure) => _changed(() {
                    input.order = order;
                    input.unsure = unsure;
                  })
                : null,
          )
        else if (item.isHotspot && item.mediaFileId != null) ...[
          if (canEdit) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(l10n.hotspotTapHint)),
          HotspotImage(
            key: ValueKey(_k(index, 'answer-hotspot')),
            fileId: item.mediaFileId!,
            mine: canEdit ? input.point : mine?.answer.point,
            regions: revealed ? item.hotspot?.regions ?? const [] : const [],
            points: revealed ? itemStats?.points ?? const [] : const [],
            onTap: canEdit && !_busy ? (p, _) => _changed(() => input.point = p) : null,
          ),
        ] else if (revealed && item.isChoice && itemStats != null) ...[
          if (inClass)
            ..._classResults(item, itemStats, mine)
          else
            VoteBars(
              options: item.options,
              counts: itemStats.optionCounts,
              answered: itemStats.answeredCount,
              showCorrect: true,
              mine: mineOptions,
              otherCount: item.allowOther ? (itemStats.otherCount ?? 0) : null,
              mineOther: mine?.answer.isOther ?? false,
            ),
          // T-QST-13: the student's own "Other" answer stays visible next to the class results (and in the history).
          if (mine?.answer.other case final other?)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(l10n.liveOtherWithText(other), key: ValueKey(_k(index, 'my-other'))),
            ),
        ] else if (item.isChoice) ...[
          for (var i = 0; i < item.options.length; i++)
            (inClass ? _ClassOptionTile.new : _OptionTile.new)(
              key: ValueKey(_k(index, 'option-$i')),
              caption: optionCaption(item.options[i].label, i),
              letter: optionLetter(i),
              option: item.options[i],
              multi: item.type == 'multi',
              selected: input.chosen.contains(item.options[i].id),
              showCorrect: revealed,
              onTap: canEdit && !_busy
                  ? () => _changed(() {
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
          // T-QST-13: "Other" with the student's own words.
          if (item.type == 'single' && item.allowOther) ...[
            (inClass ? _ClassOptionTile.new : _OptionTile.new)(
              key: ValueKey(_k(index, 'option-other')),
              caption: l10n.liveOtherOption,
              letter: '…',
              option: ActivityOption(label: l10n.liveOtherOption),
              multi: false,
              selected: input.other,
              showCorrect: false,
              onTap: canEdit && !_busy
                  ? () => _changed(() {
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
                        key: ValueKey(_k(index, 'answer-other')),
                        controller: input.otherText,
                        enabled: !_busy,
                        maxLength: otherTextMaxChars,
                        hint: l10n.liveOtherHint,
                        boxed: true,
                        onChanged: (_) => _changed(() {}),
                      )
                    : Text(input.otherText.text, key: ValueKey(_k(index, 'my-other'))),
              ),
          ],
        ] else if (item.isImage) ...[
          if (canEdit)
            ImageUploadField(
              key: ValueKey('upload-${item.id}'),
              courseId: widget.courseId,
              purpose: UploadPurpose.answerImage,
              fileId: input.fileId,
              enabled: !_busy,
              keyPrefix: _k(index, 'answer-image'),
              label: l10n.liveUploadImage,
              onChanged: (id) => _changed(() => input.fileId = id),
            )
          else if (mine?.answer.fileId != null)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: MediaImage(
                key: ValueKey(_k(index, 'my-image')),
                fileId: mine!.answer.fileId!,
                url: mine.answer.fileUrl,
                expired: mine.answer.fileExpired,
              ),
            ),
          const SizedBox(height: 8),
          if (canEdit)
            UTextField(
              key: ValueKey(_k(index, 'answer-note')),
              controller: input.note,
              enabled: !_busy,
              maxLength: item.maxChars ?? 1000,
              label: l10n.liveImageNote,
              boxed: true,
              onChanged: (_) => _changed(() {}),
            )
          else if (mine?.answer.note != null)
            Text(mine!.answer.note!, key: ValueKey(_k(index, 'my-note'))),
        ] else if (canEdit)
          UTextField(
            key: ValueKey(_k(index, 'answer-text')),
            controller: input.text,
            enabled: !_busy,
            minLines: 3,
            maxLines: 8,
            maxLength: item.maxChars ?? 1000,
            hint: l10n.liveTextHint,
            boxed: true,
            onChanged: (_) => _changed(() {}),
          )
        else
          ReadOnlyAnswer(input.text.text, key: ValueKey(_k(index, 'my-text'))),
        if (fieldError != null)
          Text(
            fieldError,
            key: ValueKey(_k(index, 'answer-field-error')),
            style: TextStyle(color: theme.colorScheme.error),
          ),
        // On a class page the one question's verdict stands under the title.
        if (revealed && mine?.isCorrect != null && !(inClass && !isSet))
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              mine!.isCorrect! ? l10n.liveCorrect : l10n.liveWrong,
              key: ValueKey(_k(index, mine.isCorrect! ? 'answer-correct' : 'answer-wrong')),
              textAlign: TextAlign.center,
              style: theme.textTheme.titleLarge?.copyWith(color: mine.isCorrect! ? context.appColors.success : context.appColors.danger),
            ),
          ),
      ],
    );
  }

  /// The screen stays on while the question or the paper is open: thinking is not touching, and a paper that went dark
  /// would count as left (SDD §22.32.5).
  @override
  Widget build(BuildContext context) => KeepAwakeWhile(
    on: ref.watch(liveProvider(widget.courseId).select((s) => s.activities[_aid]?.isOpen ?? false)),
    child: _content(context),
  );

  /// Not the question itself (loading, ended, an exam): on a class page it stands under the page's head.
  Widget _bare(Widget child) => ClassFocus.maybeOf(context) == null ? child : ClassPage.around(whole: child);

  Widget _content(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final liveState = ref.watch(liveProvider(widget.courseId));
    ref.listen<LiveActivity?>(liveProvider(widget.courseId).select((s) => s.activities[_aid]), _onLive);
    // The key shown (or hidden) after the question closed: the live channel no longer holds it.
    ref.listen<int?>(liveProvider(widget.courseId).select((s) => s.changedRevision['activities']), (_, _) {
      final s = ref.read(liveProvider(widget.courseId));
      if (s.changedId['activities'] != _aid || s.activities[_aid] != null || _isExam) return;
      if (ref.read(courseProvider(widget.courseId)).value?.studentHistoryEnabled != true) return;
      spreadFetch(() async {
        if (!mounted) return;
        await _fetchRest();
        if (mounted && _rest != null) setState(() => _settledLive = null);
        if (mounted) await _fetchMine();
      });
    });
    ref.listen<SendState?>(outboxProvider.select((m) => m[_aid]?.state), _onSent);
    final live = liveState.activities[_aid] ?? _settledLive;
    final rest = _rest;
    // M5-F04: a scored exam has its own paper (student order, drafts, whole-paper hand-in).
    _isExam = _isExam || (live?.isExam ?? false) || (rest?.isExam ?? false);
    if (_isExam) {
      return _bare(
        ExamAnswerView(
          key: ValueKey('exam-$_aid'),
          courseId: widget.courseId,
          activityId: _aid,
          paper: rest,
          mine: _mineRead,
          onWithheld: _forgetPaper,
        ),
      );
    }
    final kind = live?.kind ?? rest?.kind;
    if (kind != null && !knownActivityKinds.contains(kind)) {
      return _bare(const SingleChildScrollView(padding: EdgeInsets.all(16), child: UpdateNeeded.activity()));
    }
    if (live == null && rest == null) {
      return _bare(
        _restFailed
            ? EmptyView(
                key: const ValueKey('activity-ended'),
                icon: AppIcons.circleCheckBig,
                kind: EmptyKind.ended,
                message: l10n.liveEnded,
                hint: l10n.emptyEndedHint,
              )
            : const ULoading(),
      );
    }
    final locked = live?.needsRest ?? false;
    if (locked && rest == null && !_restFailed) return _bare(const ULoading());
    if (locked && rest == null) {
      return _bare(
        ErrorView(
          key: const ValueKey('activity-load-failed'),
          error: StateError('activity'),
          subject: l10n.tabActivities,
          onRetry: () {
            setState(() => _restFailed = false);
            _fetchRest();
          },
        ),
      );
    }
    final allItems = live != null && !locked
        ? [for (final i in live.items) ActivityItem.fromJson(i)]
        : rest?.items ?? const <ActivityItem>[];
    final isSet = live?.isSet ?? rest!.isSet;
    final items = [
      for (final i in isSet ? allItems : allItems.take(1))
        if (i.id != null) i,
    ];
    if (items.isEmpty) return _bare(EmptyView(key: const ValueKey('activity-no-items'), message: l10n.itemAnalysisNoItems));
    final phase = live?.phase ?? rest!.status;
    final title = live?.title ?? rest!.title;
    final anonymous = live?.anonymous ?? rest!.anonymous;
    final allowRevise = live?.allowRevise ?? rest!.allowRevise;
    final revealed = live?.revealed ?? rest!.revealed;
    final group = live?.isGroup ?? rest!.isGroup;
    final liveGroup = live?.group;
    final myGroup = liveGroup != null ? MyGroup.fromJson(liveGroup) : _myGroup;
    final noGroup = group && myGroup == null && _groupKnown;
    final endsAt = live?.endsAt ?? rest?.endsAt;
    final open = phase == 'open';
    _items = items;
    _endsAt = endsAt;
    _runNo = live?.runNo ?? rest!.runNo;
    if (open && _draftRun != _runNo) {
      _draftRun = _runNo;
      unawaited(_restoreDraft(_runNo));
    }
    final timeUp = endsAt != null && liveState.serverNow() > endsAt;
    final answered = _mine.isNotEmpty || (live?.mine.isNotEmpty ?? false) || (live?.submissionRev ?? 0) > 0;
    // SDD §22.49: nobody answers during the discussion; after it, one more vote while the key is still hidden.
    final discussEnd = live?.discussionEndsAt;
    final discussing = open && discussEnd != null && liveState.serverNow() < discussEnd;
    final revote = open && discussEnd != null && !discussing && !revealed && answered && !_revoted && !(live?.revoted ?? false);
    // The key shows once answered (revealed): from then on the answer is final, as the server enforces.
    final held = open && (live?.held ?? false);
    final canEdit = open && !timeUp && !noGroup && !discussing && !held && (!answered || revote || (_editing && !revealed));
    final askConfidence = (live?.confidence ?? false) && !isSet && !group && items.first.isChoice;
    final askReason = (live?.reason ?? false) && !isSet && !group && items.first.isChoice;
    final online = ref.watch(onlineProvider).value ?? true;
    final pending = ref.watch(outboxProvider.select((m) => m[_aid]?.pending ?? false));
    final sending = ref.watch(outboxProvider.select((m) => m[_aid]?.onItsWay ?? false)) || _busy;
    final statsMap = live?.stats;
    final stats = statsMap != null ? ActivityStats.fromJson(statsMap) : _restStats;
    final ready = isSet
        ? items.any((i) => _input(i.id!).valid(i)) && items.every((i) => !_input(i.id!).touched(i) || _input(i.id!).valid(i))
        : _input(items.first.id!).valid(items.first) && (!askConfidence || _confidence != null);
    MyAnswer? latest;
    for (final m in _mine.values) {
      if (latest == null || m.submittedAt > latest.submittedAt) latest = m;
    }
    final byMate = group && latest != null && !latest.submittedByMe;

    final canRevise = !canEdit && answered && open && !timeUp && !discussing && !held && allowRevise && !revealed && !noGroup;
    if (ClassFocus.maybeOf(context) != null) {
      return _classPage((
        live: live,
        offsetMs: liveState.offsetMs,
        items: items,
        isSet: isSet,
        title: isSet || !titleRepeatsPrompt(title, items.first.prompt) ? title : null,
        open: open,
        timeUp: timeUp,
        endsAt: endsAt,
        revealed: revealed,
        answered: answered,
        canEdit: canEdit,
        canRevise: canRevise,
        anonymous: anonymous,
        group: group,
        myGroup: myGroup,
        noGroup: noGroup,
        byMate: byMate,
        discussEnd: discussing ? discussEnd : null,
        held: held,
        revote: revote,
        askConfidence: askConfidence,
        askReason: askReason,
        online: online,
        pending: pending,
        sending: sending,
        ready: ready,
        latest: latest,
        stats: stats,
      ));
    }

    // Top-aligned: a one-question page starts where the eye does instead of floating mid-screen.
    return Align(
      alignment: Alignment.topCenter,
      child: SingleChildScrollView(
        controller: _scroll,
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // A question saved without a title is named after the start of its prompt, which stands right below.
              if (isSet || !titleRepeatsPrompt(title, items.first.prompt)) ...[
                Text(title, textAlign: TextAlign.center, style: theme.textTheme.titleLarge),
                const SizedBox(height: 8),
              ],
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  PaperTag(isSet ? l10n.actSetCount(items.length) : actTypeLabel(l10n, items.first.type)),
                  if (anonymous) PaperTag(l10n.liveAnonymousNotice, key: const ValueKey('anonymous-notice'), icon: AppIcons.eyeOff),
                  if (group && myGroup != null)
                    PaperTag(l10n.liveMyGroup(myGroup.name), key: const ValueKey('my-group'), icon: AppIcons.users),
                  if (open && endsAt != null)
                    Countdown(
                      key: ValueKey('cd-$endsAt'),
                      endsAt: endsAt,
                      offsetMs: liveState.offsetMs,
                      style: theme.textTheme.headlineSmall,
                    ),
                ],
              ),
              if (group && myGroup != null && !answered && open)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    l10n.liveGroupHint,
                    key: const ValueKey('group-hint'),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
              if (noGroup)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(l10n.err_live_errNoGroup, key: const ValueKey('no-group'), textAlign: TextAlign.center),
                ),
              if (answered && !_editing && !revote)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: SubmittedReceipt(
                    title: byMate
                        ? l10n.liveAnsweredByGroup
                        : latest != null && latest.submittedAt > 0
                        ? l10n.liveAnsweredAt(clockTime(latest.submittedAt))
                        : l10n.liveAnswered,
                    titleKey: const ValueKey('answered'),
                    note: l10n.liveAnsweredNote,
                  ),
                ),
              const SizedBox(height: 16),
              for (var i = 0; i < items.length; i++) ...[
                if (i > 0) const RuleDivider(height: 32),
                if (isSet) ?PartHeading.above(items, i),
                _itemView(
                  context,
                  index: i,
                  item: items[i],
                  isSet: isSet,
                  canEdit: canEdit,
                  revealed: revealed,
                  itemStats: stats?.item(items[i].id),
                ),
              ],
              if (revealed && !isSet)
                if (_mine[items.first.id] case MyAnswer(:final confidence?, :final isCorrect?))
                  CalibrationNote(
                    confidence: confidence,
                    correct: isCorrect,
                    onHistory: () => showMyCalibration(context, ref, widget.courseId),
                  ),
              const SizedBox(height: 12),
              if (held)
                Semantics(
                  liveRegion: true,
                  container: true,
                  child: Text(
                    l10n.decisionStudentHeld,
                    key: const ValueKey('answer-held'),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleMedium,
                  ),
                ),
              if (discussing) DiscussionNotice(endsAt: discussEnd, offsetMs: liveState.offsetMs, onDone: () => setState(() {})),
              if (revote)
                Text(
                  l10n.learnRevoteHint,
                  key: const ValueKey('revote-hint'),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleMedium,
                ),
              // Locked / closed / time-up are announced to a screen reader when they appear (liveRegion).
              if (!open)
                Semantics(
                  liveRegion: true,
                  container: true,
                  child: Text(
                    settlingStatuses.contains(phase) || phase == 'closed'
                        ? (answered ? l10n.liveEnded : l10n.liveEndedUnanswered)
                        : actStatusLabel(l10n, phase),
                    key: const ValueKey('activity-closed'),
                    textAlign: TextAlign.center,
                  ),
                )
              else if (timeUp && !answered)
                Semantics(
                  liveRegion: true,
                  container: true,
                  child: Text(l10n.err_live_errTimeUp, key: const ValueKey('time-up'), textAlign: TextAlign.center),
                ),
              ErrorBanner(error: _error),
              if (canEdit && askConfidence) ...[
                const SizedBox(height: 8),
                ConfidencePicker(value: _confidence, onChanged: _busy ? null : (v) => _changed(() => _confidence = v)),
              ],
              if (canEdit && askReason) ...[
                const SizedBox(height: 8),
                UTextField(
                  key: const ValueKey('answer-reason'),
                  controller: _reason,
                  enabled: !_busy,
                  maxLength: reasonMaxChars,
                  label: l10n.reasonLabel,
                  helper: l10n.reasonHelper,
                  helperMaxLines: 3,
                  onChanged: (_) => _changed(() {}),
                ),
              ],
              if (canEdit) ...[
                // D10: a saved draft is not a sent answer, and says so next to the button.
                ValueListenableBuilder<DraftStatus>(
                  valueListenable: _drafts.status,
                  builder: (context, st, _) {
                    if (st.failed) {
                      return Semantics(
                        liveRegion: true,
                        child: Text(
                          l10n.liveDraftSaveFailed,
                          key: const ValueKey('live-draft-failed'),
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodyMedium?.copyWith(color: context.appColors.brick),
                        ),
                      );
                    }
                    final at = st.savedAt;
                    if (at == null || pending) return const SizedBox.shrink();
                    return Semantics(
                      liveRegion: true,
                      child: Text(
                        l10n.liveDraftSavedAt(_hourMinute(at)),
                        key: const ValueKey('live-draft-saved'),
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodySmall,
                      ),
                    );
                  },
                ),
                if (!online)
                  Semantics(
                    liveRegion: true,
                    container: true,
                    child: Text(l10n.liveOfflineNotice, key: const ValueKey('offline'), textAlign: TextAlign.center),
                  ),
                const SizedBox(height: 8),
                UWidePrimary(
                  alignment: Alignment.center,
                  child: SubmitButton(
                    key: const ValueKey('submit-answer'),
                    // On its way, or waiting in the outbox: then the button sends it now instead of queuing a second copy.
                    label: sending
                        ? l10n.outboxSending
                        : pending
                        ? l10n.outboxRetryNow
                        : revote
                        ? l10n.learnSubmitSecond
                        : _editing
                        ? l10n.liveSubmitRevision
                        : (isSet ? l10n.liveSubmitSet : l10n.liveSubmit),
                    busy: sending,
                    // Offline still presses (D1): the answer goes into the outbox and out when the connection returns.
                    onPressed: pending
                        ? () => unawaited(_outbox.flush())
                        : ready
                        ? () => isSet ? _submitSet(items) : _submitOne(items.first, askConfidence: askConfidence, askReason: askReason)
                        : null,
                  ),
                ),
                if (_editing)
                  UButton.quiet(
                    key: const ValueKey('cancel-revise'),
                    onPressed: _busy
                        ? null
                        : () => setState(() {
                            _editing = false;
                            for (final m in _mine.values) {
                              _input(m.itemId).fill(m.answer);
                            }
                          }),
                    label: Text(l10n.cancel),
                  ),
              ] else if (canRevise)
                UButton.secondary(
                  key: const ValueKey('revise-answer'),
                  onPressed: () => setState(() => _editing = true),
                  icon: AppIcons.pencil,
                  label: Text(l10n.liveRevise),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// The question as the class is on it (ClassPage): answering, sent, over, or the answer out, one thing at a time.
  Widget _classPage(_Now q) {
    final l10n = AppLocalizations.of(context);
    final name = q.isSet ? l10n.actSetCount(q.items.length) : actTypeLabel(l10n, q.items.first.type);
    final endsAt = q.endsAt;
    final state = q.revealed
        ? Text(l10n.liveAnswerOut)
        : !q.open || q.timeUp
        ? Text(l10n.attPhaseClosed)
        : endsAt == null
        ? null
        : Countdown(key: ValueKey('cd-$endsAt'), endsAt: endsAt, offsetMs: q.offsetMs, compact: true);
    final over = !q.open || q.timeUp;
    final question = q.canEdit || q.held || q.discussEnd != null || q.noGroup || _reading;
    final (children, foot, links) = q.revealed
        ? _classRevealed(q)
        : question
        ? _classQuestion(q)
        : _classWaiting(q, over: over);
    return ClassPage(
      name: name,
      state: state,
      notices: widget.notices,
      scroll: _scroll,
      foot: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          StudentPulseCard(courseId: widget.courseId),
          ErrorBanner(error: _error),
          ...foot,
        ],
      ),
      links: links,
      children: children,
    );
  }

  List<Widget> _classItems(_Now q) => [
    for (var i = 0; i < q.items.length; i++)
      Padding(
        padding: EdgeInsets.fromLTRB(ClassMetrics.side, i > 0 ? 24 : 0, ClassMetrics.side, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (q.isSet) ?PartHeading.above(q.items, i),
            _itemView(
              context,
              index: i,
              item: q.items[i],
              isSet: q.isSet,
              canEdit: q.canEdit,
              revealed: q.revealed,
              itemStats: q.stats?.item(q.items[i].id),
              inClass: true,
            ),
          ],
        ),
      ),
  ];

  (List<Widget>, List<Widget>, ClassLinks?) _classQuestion(_Now q) {
    final l10n = AppLocalizations.of(context);
    final soft = ClassLine.style(context);
    final text = soft.copyWith(fontSize: 15);
    final roster = q.live?.rosterCount ?? 0;
    final answered = math.max(q.live?.answeredCount ?? 0, q.answered ? 1 : 0);
    final first = q.items.first;
    final picked = !q.isSet && first.type == 'single' && !q.revote && !_editing
        ? first.options.indexWhere((o) => _input(first.id!).chosen.contains(o.id))
        : -1;
    // A tap on an option is as good as kept; what was written says that it is kept, and that it is not sent.
    final wrote = q.isSet || !first.isChoice || _input(first.id!).other;
    final submit = q.sending
        ? l10n.outboxSending
        : q.pending
        ? l10n.outboxRetryNow
        : q.revote
        ? l10n.learnSubmitSecond
        : _editing
        ? l10n.liveSubmitRevision
        : q.isSet
        ? l10n.liveSubmitSet
        : picked >= 0
        ? l10n.liveSubmitChoice(optionLetter(picked))
        : first.isChoice && !q.ready && !_input(first.id!).touched(first)
        ? l10n.livePickFirst
        : l10n.liveSubmit;
    return (
      [
        if (q.title != null) ClassLine(q.title!, strong: true, top: 12),
        if (q.revote)
          Semantics(liveRegion: true, child: ClassLine(l10n.learnRevoteHint, key: const ValueKey('revote-hint'), strong: true, top: 12)),
        if (_reading && q.latest != null && q.latest!.submittedAt > 0)
          ClassLine(l10n.liveAnsweredAt(clockTime(q.latest!.submittedAt)), key: const ValueKey('answered-at'), top: 12),
        ..._classItems(q),
        if (q.canEdit && (q.askConfidence || q.askReason))
          Padding(
            padding: const EdgeInsets.fromLTRB(ClassMetrics.side, 8, ClassMetrics.side, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [
                if (q.askConfidence) ConfidencePicker(value: _confidence, onChanged: _busy ? null : (v) => _changed(() => _confidence = v)),
                if (q.askReason)
                  UTextField(
                    key: const ValueKey('answer-reason'),
                    controller: _reason,
                    enabled: !_busy,
                    maxLength: reasonMaxChars,
                    label: l10n.reasonLabel,
                    helper: l10n.reasonHelper,
                    helperMaxLines: 3,
                    onChanged: (_) => _changed(() {}),
                  ),
              ],
            ),
          ),
        if (q.anonymous) ClassLine(l10n.liveAnonymousNotice, key: const ValueKey('anonymous-notice'), top: 8),
        if (q.group && q.myGroup != null) ...[
          ClassLine(l10n.liveMyGroup(q.myGroup!.name), key: const ValueKey('my-group'), top: 8),
          if (!q.answered) ClassLine(l10n.liveGroupHint, key: const ValueKey('group-hint'), top: 4),
        ],
        const SizedBox(height: 16),
      ],
      [
        if (!q.canEdit) ...[
          if (q.held)
            Semantics(
              liveRegion: true,
              child: Text(
                l10n.decisionStudentHeld,
                key: const ValueKey('answer-held'),
                textAlign: TextAlign.center,
                style: ClassLine.style(context, strong: true),
              ),
            )
          else if (q.discussEnd case final end?)
            DiscussionNotice(endsAt: end, offsetMs: q.offsetMs, onDone: () => setState(() {}))
          else if (q.noGroup)
            Text(l10n.err_live_errNoGroup, key: const ValueKey('no-group'), textAlign: TextAlign.center, style: soft)
          else ...[
            ClassButton.outline(key: const ValueKey('hide-question'), label: l10n.liveHideQuestion, onPressed: () => _read(false)),
          ],
        ] else ...[
          // D10: a saved draft is not a sent answer, and says so next to the button.
          ValueListenableBuilder<DraftStatus>(
            valueListenable: _drafts.status,
            builder: (context, st, _) {
              final at = st.savedAt;
              if (!st.failed && (at == null || q.pending || !wrote)) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    st.failed ? l10n.liveDraftSaveFailed : l10n.liveDraftSavedAt(_hourMinute(at!)),
                    key: ValueKey(st.failed ? 'live-draft-failed' : 'live-draft-saved'),
                    style: st.failed ? text.copyWith(color: context.appColors.danger) : text,
                  ),
                ),
              );
            },
          ),
          if (!q.online)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Semantics(
                liveRegion: true,
                container: true,
                child: Text(l10n.liveOfflineNotice, key: const ValueKey('offline'), style: text),
              ),
            ),
          if (q.live != null && roster > 0)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 0, ClassMetrics.lineEnd),
              child: Semantics(
                label: q.group ? l10n.liveAnsweredGroupsShare(answered, roster) : l10n.liveAnsweredShare(answered, roster),
                child: ClassDots.line(key: const ValueKey('class-dots'), total: roster, filled: answered, seed: '$_aid/$_runNo'),
              ),
            ),
          Row(
            spacing: ClassMetrics.panelGap,
            children: [
              Expanded(
                child: ClassButton(
                  key: const ValueKey('submit-answer'),
                  height: 60,
                  // On its way, or waiting in the outbox: then the button sends it now instead of queuing a second copy.
                  label: submit,
                  busy: q.sending,
                  // Offline still presses (D1): the answer goes into the outbox and out when the connection returns.
                  onPressed: q.pending
                      ? () => unawaited(_outbox.flush())
                      : q.ready
                      ? () => q.isSet ? _submitSet(q.items) : _submitOne(first, askConfidence: q.askConfidence, askReason: q.askReason)
                      : null,
                ),
              ),
              if (_classTools)
                ClassRoundButton(
                  key: const ValueKey('answer-more'),
                  icon: AppIcons.hand,
                  tooltip: l10n.liveClassTools,
                  onPressed: () => unawaited(_openClassTools(context, widget.courseId)),
                ),
            ],
          ),
        ],
      ],
      ClassLinks(
        links: [
          if (_editing)
            (
              key: const ValueKey('cancel-revise'),
              label: l10n.cancel,
              onPressed: _busy
                  ? null
                  : () => setState(() {
                      _editing = false;
                      for (final m in _mine.values) {
                        _input(m.itemId).fill(m.answer);
                      }
                    }),
            )
          else if (q.canRevise)
            _revise(q),
        ],
      ),
    );
  }

  /// Sent, or too late to send: the class as it comes in, and nothing to do.
  (List<Widget>, List<Widget>, ClassLinks?) _classWaiting(_Now q, {required bool over}) {
    final l10n = AppLocalizations.of(context);
    final (ways, links) = _classWays(q);
    final roster = q.live?.rosterCount ?? 0;
    final answered = math.max(q.live?.answeredCount ?? 0, q.answered ? 1 : 0);
    final chosen = _chosen(q.items.first, isSet: q.isSet, words: true);
    final said = [
      if (!q.answered)
        l10n.liveNoAnswerFromYou
      else if (q.byMate)
        l10n.liveAnsweredByGroup
      else if (chosen != null)
        l10n.liveYouChose(chosen),
      if (q.answered && !over && q.items.any((i) => i.isChoice || i.isNumeric)) l10n.liveNoVerdictYet else if (over) l10n.liveWaitForAnswer,
    ].join(l10n.localeName.startsWith('zh') ? '' : ' ');
    final title = !over
        ? l10n.liveReceived
        : q.open
        ? l10n.liveTimeIsUp
        : l10n.liveOver;
    return (
      [
        Semantics(
          key: ValueKey(
            over
                ? q.open
                      ? 'time-up'
                      : 'activity-closed'
                : 'answered',
          ),
          liveRegion: true,
          container: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [ClassTitle(title), if (said.isNotEmpty) ClassLine(said, top: 8)],
          ),
        ),
        if (roster > 0) ...[
          const ClassGap(),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: ClassMetrics.textSide),
            child: ClassDots.field(
              key: const ValueKey('class-dots'),
              total: roster,
              filled: answered,
              seed: '$_aid/$_runNo',
              me: q.noGroup
                  ? null
                  : q.answered
                  ? MyDot.counted
                  : MyDot.waiting,
              mySeed: q.group ? q.myGroup?.id ?? '' : _userId,
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(ClassMetrics.textSide, 20, ClassMetrics.textSide, 16),
            child: Text(
              q.group ? l10n.liveAnsweredGroupsShare(answered, roster) : l10n.liveAnsweredShare(answered, roster),
              key: const ValueKey('class-answered'),
              textAlign: TextAlign.center,
              style: ClassLine.style(context, strong: true).copyWith(fontSize: 16),
            ),
          ),
        ],
      ],
      ways,
      links,
    );
  }

  (List<Widget>, List<Widget>, ClassLinks?) _classRevealed(_Now q) {
    final l10n = AppLocalizations.of(context);
    final (ways, links) = _classWays(q);
    final first = q.items.first;
    final stats = q.stats?.item(first.id);
    final mine = _mine[first.id];
    if (q.isSet || !first.isChoice) {
      return (
        [
          Semantics(liveRegion: true, child: ClassTitle(l10n.liveAnswerIsOut)),
          if (!q.answered) ClassLine(l10n.liveNoAnswerFromYou, top: 8),
          ..._classItems(q),
          const SizedBox(height: 16),
        ],
        ways,
        links,
      );
    }
    final right = [
      for (var i = 0; i < first.options.length; i++)
        if (first.options[i].isCorrect == true) i,
    ];
    final only = right.length == 1 ? splitGloss(optionText(first.options[right.single].label, right.single) ?? '').text : '';
    final title = right.isEmpty
        ? l10n.liveClassAnswers
        : _answerIs(
            only.isNotEmpty && only.runes.length <= 10 && !mayHaveMath(only) ? only : right.map(optionLetter).join(l10n.listSeparator),
          );
    final chosen = _chosen(first, isSet: false, words: false);
    final same = stats == null || mine == null || mine.answer.options.length != 1
        ? null
        : (stats.optionCounts[mine.answer.options.single] ?? 1) - 1;
    final said = [
      if (mine?.isCorrect ?? false) l10n.liveYouWereRight,
      if (!q.answered)
        l10n.liveNoAnswerFromYou
      else if (chosen != null)
        same == null
            ? l10n.liveYouChose(chosen)
            : same > 0
            ? l10n.liveSameChoice(same, chosen)
            : l10n.liveOnlyYou(chosen),
    ].join(l10n.localeName.startsWith('zh') ? '' : ' ');
    return (
      [
        Semantics(
          liveRegion: true,
          container: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ClassTitle(title, side: ClassMetrics.side + AppSpacing.xs),
              if (said.isNotEmpty)
                Padding(
                  key: mine?.isCorrect == null ? null : ValueKey(mine!.isCorrect! ? 'answer-correct' : 'answer-wrong'),
                  padding: const EdgeInsets.fromLTRB(ClassMetrics.side + AppSpacing.xs, ClassMetrics.lineTop, ClassMetrics.side, 0),
                  child: Text(said, style: ClassLine.style(context)),
                ),
            ],
          ),
        ),
        const SizedBox(height: ClassMetrics.underLine),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: ClassMetrics.side),
          child: Column(
            key: const ValueKey('vote-bars'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: stats == null
                ? [
                    for (var i = 0; i < first.options.length; i++)
                      _ClassOptionTile(
                        caption: optionCaption(first.options[i].label, i),
                        letter: optionLetter(i),
                        option: first.options[i],
                        multi: first.type == 'multi',
                        selected: mine?.answer.options.contains(first.options[i].id) ?? false,
                        showCorrect: true,
                        onTap: null,
                      ),
                  ]
                : _classResults(first, stats, mine),
          ),
        ),
        if (mine case MyAnswer(:final confidence?, :final isCorrect?))
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: ClassMetrics.side),
            child: CalibrationNote(
              confidence: confidence,
              correct: isCorrect,
              onHistory: () => showMyCalibration(context, ref, widget.courseId),
            ),
          ),
        const SizedBox(height: 16),
      ],
      ways,
      links,
    );
  }

  List<Widget> _classResults(ActivityItem item, ItemStats stats, MyAnswer? mine) {
    final l10n = AppLocalizations.of(context);
    final others = item.allowOther ? stats.otherCount ?? 0 : null;
    final counts = [for (final o in item.options) stats.optionCounts[o.id] ?? 0, ?others];
    final most = counts.fold(0, math.max);
    return [
      for (var i = 0; i < counts.length; i++)
        () {
          final option = i < item.options.length ? item.options[i] : null;
          final chosen = option == null ? mine?.answer.isOther ?? false : mine?.answer.options.contains(option.id) ?? false;
          final correct = option?.isCorrect == true;
          final n = counts[i];
          return ClassResult(
            key: ValueKey('bar-$i'),
            letter: option == null ? '…' : optionLetter(i),
            text: option == null ? l10n.liveOtherOption : optionText(option.label, i),
            spoken: [
              if (option == null) l10n.liveOtherOption else optionCaption(option.label, i),
              l10n.liveVotes(n, stats.answeredCount == 0 ? 0 : (n * 100 / stats.answeredCount).round()),
              if (chosen) l10n.liveYourChoice,
              if (correct) l10n.liveCorrectAnswer,
            ].join(', '),
            count: n,
            most: most,
            correct: correct,
            mine: chosen,
            yours: l10n.liveYou,
            countKey: ValueKey('bar-count-$i'),
            correctKey: ValueKey('correct-$i'),
          );
        }(),
    ];
  }

  /// Chinese and Latin letters stand a space apart.
  String _answerIs(String text) {
    final l10n = AppLocalizations.of(context);
    final latin = l10n.localeName.startsWith('zh') && text.codeUnitAt(0) < 0x2e80;
    return l10n.liveAnswerIs(latin ? ' $text' : text);
  }

  /// What I chose, by letter and, where [words] and short, by its text: "C 交易".
  String? _chosen(ActivityItem item, {required bool isSet, required bool words}) {
    final a = _mine[item.id]?.answer;
    if (isSet || !item.isChoice || a == null) return null;
    if (a.isOther) {
      final l10n = AppLocalizations.of(context);
      final own = a.other?.trim() ?? '';
      return own.isEmpty || own.runes.length > 24 ? l10n.liveOtherOption : l10n.liveOtherWithText(own);
    }
    final at = [
      for (var i = 0; i < item.options.length; i++)
        if (a.options.contains(item.options[i].id)) i,
    ];
    if (at.isEmpty) return null;
    if (at.length > 1 || !words) return at.map(optionLetter).join(AppLocalizations.of(context).listSeparator);
    final text = splitGloss(optionText(item.options[at.single].label, at.single) ?? '').text;
    return text.isEmpty || text.runes.length > 12 || mayHaveMath(text) ? optionLetter(at.single) : '${optionLetter(at.single)} $text';
  }

  bool get _classTools => ref.watch(liveProvider(widget.courseId).select((s) => s.qa.open || s.qa.questions.isNotEmpty || s.feedback.open));

  ({Key key, String label, VoidCallback? onPressed}) _revise(_Now q) => (
    key: const ValueKey('revise-answer'),
    label: AppLocalizations.of(context).liveRevise,
    onPressed: () => setState(() {
      _editing = true;
      _reading = false;
    }),
  );

  void _read(bool on) {
    setState(() => _reading = on);
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  /// Where to go from a page with nothing left to do: practise what was wrong, else ask.
  (List<Widget>, ClassLinks) _classWays(_Now q) {
    final l10n = AppLocalizations.of(context);
    final (:wall, :feedback) = ref.watch(
      liveProvider(widget.courseId).select((s) => (wall: s.qa.open || s.qa.questions.isNotEmpty, feedback: s.feedback.open)),
    );
    final history = ref.watch(courseProvider(widget.courseId)).value?.studentHistoryEnabled ?? false;
    final wrong = q.revealed && history && !q.anonymous && _mine.values.any((m) => m.isCorrect == false);
    final ask = (
      key: const ValueKey('ask-teacher'),
      label: wall ? l10n.liveAskTeacher : l10n.feedbackTitle,
      // With both open, the sheet has them side by side.
      onPressed: () =>
          unawaited(feedback ? _openClassTools(context, widget.courseId) : context.push('/courses/${widget.courseId}/live/qa')),
    );
    final read = (key: const ValueKey('show-question'), label: l10n.liveShowQuestion, onPressed: () => setState(() => _reading = true));
    final offered = wall || feedback;
    return (
      [
        if (wrong)
          ClassButton(
            key: const ValueKey('review-wrong'),
            height: ClassMetrics.buttonLow,
            label: l10n.liveReviewWrong,
            onPressed: () => context.push(Routes.study),
          )
        else if (offered)
          ClassButton.outline(key: ask.key, label: ask.label, onPressed: ask.onPressed)
        else if (!q.revealed)
          ClassButton.outline(key: read.key, label: read.label, onPressed: read.onPressed),
      ],
      ClassLinks(links: [if (q.canRevise) _revise(q), if (!q.revealed && offered) read, if (wrong && offered) ask]),
    );
  }
}

/// A question as it stands, for [_StudentActivityViewState._classPage].
typedef _Now = ({
  LiveActivity? live,
  int offsetMs,
  List<ActivityItem> items,
  bool isSet,
  String? title,
  bool open,
  bool timeUp,
  int? endsAt,
  bool revealed,
  bool answered,
  bool canEdit,
  bool canRevise,
  bool anonymous,
  bool group,
  MyGroup? myGroup,
  bool noGroup,
  bool byMate,
  int? discussEnd,
  bool held,
  bool revote,
  bool askConfidence,
  bool askReason,
  bool online,
  bool pending,
  bool sending,
  bool ready,
  MyAnswer? latest,
  ActivityStats? stats,
});

/// [ClassOption] with what an [_OptionTile] is given.
class _ClassOptionTile extends StatelessWidget {
  const _ClassOptionTile({
    super.key,
    required this.caption,
    required this.letter,
    required this.option,
    required this.multi,
    required this.selected,
    required this.showCorrect,
    required this.onTap,
  });

  final String caption;
  final String letter;
  final ActivityOption option;
  final bool multi;
  final bool selected;
  final bool showCorrect;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => ClassOption(
    letter: letter,
    text: option.label.trim() == letter ? null : option.label,
    spoken: showCorrect && option.isCorrect == true ? '$caption, ${AppLocalizations.of(context).liveCorrectAnswer}' : caption,
    selected: selected,
    multi: multi,
    picture: option.mediaFileId == null ? null : MediaImage(fileId: option.mediaFileId!, height: 52),
    onTap: onTap,
  );
}

class _OptionTile extends StatelessWidget {
  const _OptionTile({
    super.key,
    required this.caption,
    String? letter,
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
    final theme = Theme.of(context);
    final colors = context.appColors;
    final lw = context.ruleWidth;
    final correct = showCorrect && option.isCorrect == true;
    final tone = selected ? colors.accent : colors.ink;
    // A ruled row (no card): a line above, a 3px accent line and accent text when selected.
    return Semantics(
      container: true,
      inMutuallyExclusiveGroup: multi ? null : true,
      checked: selected,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(color: colors.line, width: lw),
            left: BorderSide(color: selected ? colors.accent : Colors.transparent, width: 3),
          ),
        ),
        child: URow(
          onTap: onTap,
          leading: Icon(
            multi ? (selected ? AppIcons.squareCheck : AppIcons.square) : (selected ? AppIcons.circleDot : AppIcons.circle),
            color: selected ? colors.accent : null,
          ),
          title: option.mediaFileId == null
              ? MathText(caption, style: TextStyle(color: tone))
              : Row(
                  children: [
                    Flexible(
                      child: MathText(caption, style: TextStyle(color: tone)),
                    ),
                    const SizedBox(width: 8),
                    MediaImage(fileId: option.mediaFileId!, height: 48),
                  ],
                ),
          // Correct is marked with an icon and a label, never by color alone.
          trailing: correct
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(AppIcons.circleCheck, color: colors.success),
                    const SizedBox(width: 4),
                    Text(
                      AppLocalizations.of(context).liveCorrectAnswer,
                      style: theme.textTheme.labelLarge?.copyWith(color: colors.onSuccessContainer),
                    ),
                  ],
                )
              : null,
        ),
      ),
    );
  }
}

/// Compact page for one activity from the student's list (`/courses/{cid}/activities/{aid}`).
class StudentActivityPage extends ConsumerStatefulWidget {
  const StudentActivityPage({super.key, required this.courseId, required this.activityId});
  final String courseId;
  final String activityId;

  @override
  ConsumerState<StudentActivityPage> createState() => _StudentActivityPageState();
}

class _StudentActivityPageState extends ConsumerState<StudentActivityPage> {
  /// Asked right now, it is the class's question, whichever way the student came to it, and stays so on this page.
  bool _asked = false;
  final _view = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final StudentActivityPage(:courseId, :activityId) = widget;
    _asked =
        _asked ||
        ref.watch(
          liveProvider(courseId).select((s) {
            final a = s.activities[activityId];
            return a != null && !a.isExam && a.kind != 'peer' && !a.sebLocked;
          }),
        );
    void leave() => context.canPop() ? context.pop() : context.go(Routes.courseTab(courseId, 'activities'));
    // An exam shows its own notice inside its paper.
    final notices = Consumer(
      builder: (context, ref, _) => ref.watch(outboxProvider.select((m) => m[activityId]?.send.kind == SendKind.exam))
          ? const SizedBox.shrink()
          : OutboxNotices(targetId: activityId, padding: const EdgeInsets.fromLTRB(16, 8, 16, 0)),
    );
    // An exam that asks for Safe Exam Browser shows the "open in SEB" screen instead until the request comes from SEB.
    final content = SebGate(
      activityId: activityId,
      child: Column(
        children: [
          if (!_asked) notices,
          Expanded(
            child: ExamEntryGate(
              courseId: courseId,
              activityId: activityId,
              onLeave: leave,
              child: StudentActivityView(key: _view, courseId: courseId, activityId: activityId, notices: [notices]),
            ),
          ),
        ],
      ),
    );
    final name = AppLocalizations.of(context).tabActivities;
    return ClassTime(
      on: _asked,
      child: _asked
          ? UPage(
              documentTitle: name,
              body: ClassFocus(name: name, onBack: leave, child: content),
            )
          : ExamHeadPage(name: name, body: content),
    );
  }
}

/// "Attendance is open" prompt on the student's Live page: a sheet hidden from Home is otherwise easy to miss.
class _CheckInPrompt extends StatelessWidget {
  const _CheckInPrompt({required this.courseId});
  final String courseId;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    if (ClassFocus.maybeOf(context) != null) {
      return ClassNotice(
        key: const ValueKey('check-in-prompt'),
        buttonKey: const ValueKey('go-check-in'),
        text: l10n.liveCheckInPrompt,
        action: l10n.liveGoCheckIn,
        onPressed: () => context.go('/courses/$courseId/attendance'),
      );
    }
    final c = context.appColors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      // A card framed in brick (UCard has no frame color of its own).
      child: DecoratedBox(
        key: const ValueKey('check-in-prompt'),
        decoration: BoxDecoration(
          color: c.card,
          borderRadius: BorderRadius.circular(AppRadius.card),
          border: Border.all(color: c.brick, width: context.ruleWidth),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
          child: Row(
            children: [
              Icon(AppIcons.userCheck, color: c.brick),
              const SizedBox(width: 12),
              Expanded(
                child: UTextAction(
                  text: Text(l10n.liveCheckInPrompt),
                  action: UButton(
                    key: const ValueKey('go-check-in'),
                    onPressed: () => context.go('/courses/$courseId/attendance'),
                    label: Text(l10n.liveGoCheckIn),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
