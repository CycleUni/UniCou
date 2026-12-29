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
    return UHeadBody(
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LiveBanner(courseId: widget.courseId, state: live),
          if (live.pendingCheckIn != null) _CheckInPrompt(courseId: widget.courseId),
          OutboxNotices(courseId: widget.courseId, padding: const EdgeInsets.fromLTRB(16, 8, 16, 0)),
          TodayExams(courseId: widget.courseId, openOnly: live.activities[current]?.isOpen ?? false),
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
}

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
  const StudentActivityView({super.key, required this.courseId, required this.activityId});
  final String courseId;
  final String activityId;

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
        MathText(
          item.prompt,
          textKey: ValueKey(_k(index, 'answer-prompt')),
          // One question is the page's heading; in a set each is one of many.
          style: isSet ? theme.textTheme.titleMedium : theme.textTheme.headlineSmall,
        ),
        // A hotspot's picture is where the answer goes (below).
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
            _OptionTile(
              key: ValueKey(_k(index, 'option-$i')),
              caption: optionCaption(item.options[i].label, i),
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
            _OptionTile(
              key: ValueKey(_k(index, 'option-other')),
              caption: l10n.liveOtherOption,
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
        if (revealed && mine?.isCorrect != null)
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
      return ExamAnswerView(
        key: ValueKey('exam-$_aid'),
        courseId: widget.courseId,
        activityId: _aid,
        paper: rest,
        mine: _mineRead,
        onWithheld: _forgetPaper,
      );
    }
    final kind = live?.kind ?? rest?.kind;
    if (kind != null && !knownActivityKinds.contains(kind)) {
      return const SingleChildScrollView(padding: EdgeInsets.all(16), child: UpdateNeeded.activity());
    }
    if (live == null && rest == null) {
      return _restFailed
          ? EmptyView(
              key: const ValueKey('activity-ended'),
              icon: AppIcons.circleCheckBig,
              kind: EmptyKind.ended,
              message: l10n.liveEnded,
              hint: l10n.emptyEndedHint,
            )
          : const ULoading();
    }
    final locked = live?.needsRest ?? false;
    if (locked && rest == null && !_restFailed) return const ULoading();
    if (locked && rest == null) {
      return ErrorView(
        key: const ValueKey('activity-load-failed'),
        error: StateError('activity'),
        subject: l10n.tabActivities,
        onRetry: () {
          setState(() => _restFailed = false);
          _fetchRest();
        },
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
    if (items.isEmpty) return EmptyView(key: const ValueKey('activity-no-items'), message: l10n.itemAnalysisNoItems);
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
    // The class as it stands while the question is live; afterwards the result says it all.
    final roster = live?.rosterCount ?? 0;
    final field = live == null || !open || roster == 0
        ? null
        : ({required bool large}) => _ClassField(
            answered: math.max(live.answeredCount ?? 0, answered ? 1 : 0),
            roster: roster,
            group: group,
            seed: '$_aid/$_runNo',
            mySeed: group ? myGroup?.id ?? '' : _userId,
            me: noGroup
                ? null
                : answered && !revote
                ? MyDot.counted
                : MyDot.waiting,
            large: large,
          );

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
                Text(title, style: theme.textTheme.titleLarge),
                const SizedBox(height: 8),
              ],
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                spacing: 16,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      PaperTag(isSet ? l10n.actSetCount(items.length) : actTypeLabel(l10n, items.first.type)),
                      if (anonymous) PaperTag(l10n.liveAnonymousNotice, key: const ValueKey('anonymous-notice'), icon: AppIcons.eyeOff),
                      if (group && myGroup != null)
                        PaperTag(l10n.liveMyGroup(myGroup.name), key: const ValueKey('my-group'), icon: AppIcons.users),
                    ],
                  ),
                  if (open && endsAt != null)
                    Countdown(
                      key: ValueKey('cd-$endsAt'),
                      endsAt: endsAt,
                      offsetMs: liveState.offsetMs,
                      style: AppTypography.numeralStyle(22, context.appColors.ink),
                    ),
                ],
              ),
              if (group && myGroup != null && !answered && open)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(l10n.liveGroupHint, key: const ValueKey('group-hint'), style: theme.textTheme.bodyMedium),
                ),
              if (noGroup)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(l10n.err_live_errNoGroup, key: const ValueKey('no-group')),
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
              if (field != null && answered && !_editing && !revote && !revealed)
                Padding(padding: const EdgeInsets.only(top: 20, bottom: 8), child: field(large: true)),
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
                  child: Text(l10n.decisionStudentHeld, key: const ValueKey('answer-held'), style: theme.textTheme.titleMedium),
                ),
              if (discussing) DiscussionNotice(endsAt: discussEnd, offsetMs: liveState.offsetMs, onDone: () => setState(() {})),
              if (revote) Text(l10n.learnRevoteHint, key: const ValueKey('revote-hint'), style: theme.textTheme.titleMedium),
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
                  ),
                )
              else if (timeUp && !answered)
                Semantics(liveRegion: true, container: true, child: Text(l10n.err_live_errTimeUp, key: const ValueKey('time-up'))),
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
                        style: theme.textTheme.bodySmall,
                      ),
                    );
                  },
                ),
                if (!online)
                  Semantics(liveRegion: true, container: true, child: Text(l10n.liveOfflineNotice, key: const ValueKey('offline'))),
                if (field != null) ...[const SizedBox(height: 8), field(large: false)],
                const SizedBox(height: 12),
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
              ] else if (answered && open && !timeUp && !discussing && !held && allowRevise && !revealed && !noGroup)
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
}

/// How much of the class has answered, as a figure and as a dot each, the viewer's own among them. Small above the send
/// button while composing, large once the answer is in.
class _ClassField extends StatelessWidget {
  const _ClassField({
    required this.answered,
    required this.roster,
    required this.group,
    required this.seed,
    required this.mySeed,
    required this.me,
    required this.large,
  });

  final int answered;
  final int roster;
  final bool group;
  final String seed;
  final String mySeed;
  final MyDot? me;
  final bool large;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final figure = Text(
      group ? l10n.liveAnsweredGroupsOf(answered, roster) : l10n.liveAnsweredOf(answered, roster),
      key: const ValueKey('class-answered'),
      style: large ? theme.textTheme.titleMedium : theme.textTheme.bodySmall,
    );
    final dots = ClassDots(
      key: const ValueKey('class-dots'),
      total: roster,
      filled: answered,
      seed: seed,
      me: me,
      mySeed: mySeed,
      maxDot: large ? 24 : 8,
      maxHeight: large ? 160 : 28,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: large
          ? [
              dots,
              const SizedBox(height: 16),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                spacing: 16,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  figure,
                  if (me != null && !group) Text(l10n.classYourDot, style: theme.textTheme.bodySmall),
                ],
              ),
            ]
          : [figure, const SizedBox(height: 8), dots],
    );
  }
}

/// The mark in front of an option: an open ring, or the viewer's own dot on what they chose.
class _ChoiceMark extends StatelessWidget {
  const _ChoiceMark({required this.multi, required this.selected});

  final bool multi;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    if (multi) return Icon(selected ? AppIcons.squareCheck : AppIcons.square, color: selected ? c.you : c.lineStrong);
    return SizedBox.square(
      dimension: AppIconSize.xl,
      child: DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: selected ? c.you : c.lineStrong, width: selected ? 3 : 2),
        ),
        child: AnimatedScale(
          scale: selected ? 1 : 0,
          duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : AppMotion.base,
          curve: AppMotion.curve,
          child: Center(
            child: DecoratedBox(
              decoration: BoxDecoration(color: c.you, shape: BoxShape.circle),
              child: const SizedBox.square(dimension: 12),
            ),
          ),
        ),
      ),
    );
  }
}

class _OptionTile extends StatelessWidget {
  const _OptionTile({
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
    final theme = Theme.of(context);
    final colors = context.appColors;
    final lw = context.ruleWidth;
    final correct = showCorrect && option.isCorrect == true;
    final text = theme.textTheme.titleMedium?.copyWith(fontWeight: selected ? FontWeight.w700 : FontWeight.w400);
    // A ruled row (no card): a line above; the chosen one carries the viewer's dot and bold text.
    return Semantics(
      container: true,
      inMutuallyExclusiveGroup: multi ? null : true,
      checked: selected,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(color: colors.line, width: lw),
          ),
        ),
        child: URow(
          onTap: onTap,
          padding: const EdgeInsets.symmetric(vertical: 12),
          leading: _ChoiceMark(multi: multi, selected: selected),
          title: option.mediaFileId == null
              ? MathText(caption, style: text)
              : Row(
                  children: [
                    Flexible(child: MathText(caption, style: text)),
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
class StudentActivityPage extends ConsumerWidget {
  const StudentActivityPage({super.key, required this.courseId, required this.activityId});
  final String courseId;
  final String activityId;

  @override
  Widget build(BuildContext context, WidgetRef ref) => ClassTime(
    // Asked right now, it is the class's question, whichever way the student came to it.
    on: ref.watch(liveProvider(courseId).select((s) => s.activities[activityId]?.isExam == false)),
    child: _page(context),
  );

  Widget _page(BuildContext context) => ExamHeadPage(
    name: AppLocalizations.of(context).tabActivities,
    // An exam that asks for Safe Exam Browser shows the "open in SEB" screen instead until the request comes from SEB.
    body: SebGate(
      activityId: activityId,
      child: Column(
        children: [
          // An exam shows its own notice inside its paper.
          Consumer(
            builder: (context, ref, _) => ref.watch(outboxProvider.select((m) => m[activityId]?.send.kind == SendKind.exam))
                ? const SizedBox.shrink()
                : OutboxNotices(targetId: activityId, padding: const EdgeInsets.fromLTRB(16, 8, 16, 0)),
          ),
          Expanded(
            child: ExamEntryGate(
              courseId: courseId,
              activityId: activityId,
              onLeave: () => context.canPop() ? context.pop() : context.go(Routes.courseTab(courseId, 'activities')),
              child: StudentActivityView(courseId: courseId, activityId: activityId),
            ),
          ),
        ],
      ),
    ),
  );
}

/// "Attendance is open" prompt on the student's Live page: a sheet hidden from Home is otherwise easy to miss.
class _CheckInPrompt extends StatelessWidget {
  const _CheckInPrompt({required this.courseId});
  final String courseId;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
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
