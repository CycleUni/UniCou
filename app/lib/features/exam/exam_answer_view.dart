import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../core/auth/auth_state.dart';
import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/layout/fold_split.dart';
import '../../core/network/api_client.dart' show appUpdateRequiredCode;
import '../../core/network/providers.dart' show appUpdateRequiredProvider, AppUpdateSignal;
import '../../core/platform/desktop_shell.dart';
import '../../core/platform/device_id.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/realtime/live_state.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_card.dart';
import '../../shared/math/math_text.dart';
import '../../shared/paper/paper.dart';
import '../../shared/ui/ui.dart';
import '../../shared/uploads/upload_policy.dart';
import '../../shared/widgets/app_update_dialog.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../../shared/widgets/countdown.dart';
import '../../shared/widgets/error_view.dart';
import '../../shared/widgets/submitted_receipt.dart';
import '../activities/activities_repository.dart';
import '../activities/activity_labels.dart';
import '../activities/activity_models.dart';
import '../activities/image_upload_field.dart';
import '../activities/media_image.dart';
import '../attendance/attendance_labels.dart' show clockTime;
import '../attendance/check_in_page.dart' show onlineProvider;
import '../outbox/outbox.dart';
import '../outbox/outbox_notices.dart';
import '../question_types/hotspot.dart';
import '../question_types/hotspot_view.dart';
import '../question_types/numeric.dart';
import '../question_types/numeric_answer.dart';
import '../question_types/update_needed.dart';
import '../seb/exam_protection.dart';
import 'draft_controller.dart';
import 'exam_draft_store.dart';
import 'exam_models.dart';
import 'exam_monitor.dart';
import 'exam_native_protection.dart';
import 'exam_repository.dart';
import 'explanation_field.dart';
import 'monitor_browser.dart';
import 'my_corrections_card.dart';

/// Retry delays for network / 5xx failures of a hand-in, same Idempotency-Key every time (SDD §16.8).
const examSubmitRetryDelays = [Duration(seconds: 1), Duration(seconds: 2), Duration(seconds: 4)];

/// The answer being composed for one item.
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

/// Keys of the first item stay unprefixed; later items get `item{i}-` (same scheme as the live answer view).
String _k(int i, String name) => i == 0 ? name : 'item$i-$name';

/// S-EXAM-01/02 a scored exam for a student: the paper in the student's own stable order (opening it
/// starts the attempt), countdown, every change saved as a local draft and restored after a reload,
/// hand-in confirmation, whole-paper hand-in (same Idempotency-Key on every retry; auto hand-in when the
/// time is up), revising when allowed, and — once settled and revealed — the score, the key and each
/// item's explanation.
class ExamAnswerView extends ConsumerStatefulWidget {
  const ExamAnswerView({super.key, required this.courseId, required this.activityId, this.paper, this.mine});
  final String courseId;
  final String activityId;

  /// The paper and my answers as the page around this one just read them (null: this view reads them itself).
  final Activity? paper;
  final Future<MyResponse>? mine;

  @override
  ConsumerState<ExamAnswerView> createState() => _ExamAnswerViewState();
}

class _ExamAnswerViewState extends ConsumerState<ExamAnswerView> {
  final Map<String, _Input> _inputs = {};
  Activity? _exam;
  Object? _loadError;
  bool _handedOver = false;
  MySubmission? _submission;
  final Map<String, MyAnswer> _mine = {};

  /// Local changes not handed in yet (kept over a refresh, saved as the draft).
  bool _dirty = false;
  bool _restored = false;

  /// Something was written on this page itself (not only restored from the draft) since it opened or was handed in.
  bool _written = false;
  bool _editing = false;
  bool _busy = false;
  bool _autoTried = false;
  Object? _error;
  List<String> _sentItems = const [];

  /// One key per hand-in attempt, reused on every retry; a changed paper gets a new one.
  String? _key;

  /// S-EXAM-03: reports leaving the paper while it is being answered (one per run).
  ExamMonitorReporter? _monitor;

  /// T-EXAM-11: `<user>:<run>` whose proctoring notice was accepted on this device (null: not yet).
  String? _acked;

  /// SDD §22.32.5: the exam needs a newer App (426); [_minVersion] is what the server asked for.
  bool _needsUpdate = false;
  String? _minVersion;

  /// My deadline as the last build had it (written down with a hand-in).
  int? _myEndsAt;

  /// The receipt and the outbox notice sit at the top of the paper; handing in from the bottom scrolls
  /// back to them, so "did it go?" is answered where the student is looking (D2).
  final _scroll = ScrollController();

  /// T-EXAM-14: reads the paper again when my make-up begins ([_makeupAt], server time).
  Timer? _makeupTimer;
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

  _Input _input(String itemId) => _inputs.putIfAbsent(itemId, _Input.new);

  @override
  void initState() {
    super.initState();
    // `ref` is gone by dispose(), where the pending change is still written: everything it needs is held here.
    _draftUser = _userId;
    _desktop = ref.read(desktopShellProvider);
    final repo = ref.read(examRepositoryProvider);
    _drafts = DraftController(
      store: _store,
      userId: _draftUser,
      activityId: _aid,
      snapshot: _draftSnapshot,
      upload: (d, seq) async {
        // Handed in and not touched since: the server has more than a draft.
        if (!_dirty) return;
        try {
          await repo.saveDraft(_aid, seq, d.answers);
        } on AppError catch (e) {
          // The paper is over: asking again every interval would get the same answer until the page is left.
          if (e.code != 'live.errClosed' && e.code != 'live.errAlreadyAnswered') rethrow;
        }
      },
    )..startUpload();
    _load(initial: true);
  }

  @override
  void dispose() {
    _scroll.dispose();
    // Before the inputs go: a pending change is read and written now.
    _drafts.dispose();
    _makeupTimer?.cancel();
    _monitor?.dispose();
    _desktop?.answering(this, false);
    for (final i in _inputs.values) {
      i.dispose();
    }
    super.dispose();
  }

  /// macOS and Windows: no writing help and no menu commands while the paper can be answered.
  DesktopShell? _desktop;

  /// Proctoring runs exactly while the paper can be answered ([want]); a new run gets a new reporter.
  void _syncMonitor(bool want, int runNo) {
    final cur = _monitor;
    if (want && cur != null && cur.runNo == runNo) return;
    if (!want && cur == null) return;
    cur?.dispose();
    _monitor = null;
    if (!want) return;
    final repo = ref.read(examRepositoryProvider);
    final m = _monitor = ExamMonitorReporter(
      activityId: _aid,
      userId: _userId,
      runNo: runNo,
      deviceId: ref.read(deviceIdProvider),
      store: ref.read(examMonitorStoreProvider),
      send: (body) => repo.reportMonitor(_aid, body),
    );
    unawaited(m.start());
  }

  /// A re-read after something the whole class hears at once (settled, results released), spread by [spreadFetch].
  void _loadIfMounted() {
    if (mounted) _load();
  }

  Future<void> _load({bool initial = false}) async {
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
      if (!mounted) return;
      setState(() {
        _exam = a;
        _needsUpdate = false;
        if (acked) _acked = '$_userId:${a.runNo}';
        _loadError = null;
        _submission = mine?.submission ?? a.mySubmission ?? _submission;
        if (mine != null) {
          _mine
            ..clear()
            ..addEntries([for (final r in mine.results) MapEntry(r.itemId, r)]);
        }
        // Over, with a paper of mine at the server: that one is shown, not changes on this device it never got.
        if (a.status == 'closed' && mine != null && (_submission?.handedIn ?? false) && !owed) _dirty = _restored = _editing = false;
        if (!_dirty) {
          for (final i in _inputs.values) {
            i.clear();
          }
          for (final r in _mine.values) {
            _input(r.itemId).fill(r.answer);
          }
        }
        if (draft != null) _restore(a, draft, keep: owed);
      });
    } on AppError catch (e) {
      if (!mounted) return;
      // SDD §22.32.5: this exam needs a newer App — the update notice instead of an error.
      setState(() {
        if (e.code == appUpdateRequiredCode) {
          _needsUpdate = true;
          _minVersion = e.extra['min_version'] as String?;
        } else {
          _loadError = e;
        }
      });
    } on Object catch (e) {
      if (mounted) setState(() => _loadError = e);
    }
  }

  /// A draft of this student and run, while the paper can still be answered (or revised).
  void _restore(Activity a, ExamDraft draft, {bool keep = false}) {
    final handedIn = _submission?.handedIn ?? false;
    final mine = draft.userId == _userId && draft.runNo == a.runNo;
    final usable = mine && a.status == 'open' && (!handedIn || a.allowRevise);
    if (!usable) {
      // T-EXAM-14: a make-up still to come keeps the answers written before (the paper reads closed until then).
      if (!(mine && (keep || (a.myWindow?.pending ?? false)))) unawaited(_drafts.clear());
      return;
    }
    // T-EXAM-13: only answers to the items of my paper (the server's draw), never another paper's.
    final answers = draft.answersFor([
      for (final i in a.items)
        if (i.id != null) i.id!,
    ]);
    if (answers.isEmpty) return;
    // If every restored answer matches what is already in the form, keep it clean so we do not trigger a remote draft upload.
    final same =
        [
          for (final i in a.items)
            if (i.id != null && answers.containsKey(i.id!)) i,
        ].every((i) => jsonEncode(_input(i.id!).answerFor(i).toJson()) == jsonEncode(answers[i.id!]!.toJson())) &&
        answers.length == a.items.where((i) => i.id != null && _input(i.id!).touched(i)).length;
    if (same) return;
    for (final e in answers.entries) {
      _input(e.key).fill(e.value);
    }
    _dirty = true;
    _restored = true;
    _editing = handedIn;
    _drafts.changed(); // the restored answers also go to the server
  }

  /// The paper as it is now (null before it is read): what the local draft and the server copy hold.
  ExamDraft? _draftSnapshot() {
    final a = _exam;
    if (a == null) return null;
    return ExamDraft(
      userId: _draftUser,
      runNo: a.runNo,
      savedAt: DateTime.now().millisecondsSinceEpoch,
      items: [
        for (final i in a.items)
          if (i.id != null) i.id!,
      ],
      answers: {
        for (final i in a.items)
          if (i.id != null && _input(i.id!).touched(i)) i.id!: _input(i.id!).answerFor(i),
      },
    );
  }

  void _changed(VoidCallback f) {
    setState(() {
      f();
      _dirty = _written = true;
      _key = null; // a different paper is a different request (body hash)
      _error = null;
    });
    // What was waiting to be sent is no longer what the paper says: it takes another hand-in.
    unawaited(_outbox.discard(_aid));
    _drafts.changed();
  }

  void _onLive(LiveActivity? prev, LiveActivity? next) {
    if (next == null) {
      // Settled: scores and the closed state come from D1. The whole class hears it at once, so the read is spread.
      if (prev != null) spreadFetch(_loadIfMounted);
      return;
    }
    if (prev != null && next.runNo != prev.runNo) {
      // Reset (T-LIVE-13): a new run is a new, empty paper.
      unawaited(_drafts.clear());
      unawaited(_outbox.discard(_aid));
      setState(() {
        for (final i in _inputs.values) {
          i.clear();
        }
        _mine.clear();
        _submission = null;
        _dirty = _written = false;
        _restored = false;
        _editing = false;
        _autoTried = false;
      });
      _load();
      return;
    }
    // My time ran out while others still write (T-EXAM-14), or the teacher ended the exam, maybe before my own countdown
    // fired: hand in what is on the paper now, inside the grace period. The server's draft can be 24 s old.
    // Ended by the teacher, a page nothing was written on sends nothing: the paper may be open on another device or tab,
    // and the server's draft counts.
    if (prev?.phase == 'open' && next.phase != 'open' && (next.endedReason == 'time_up' || _written)) _timeUp();
    if (next.revealed != (prev?.revealed ?? next.revealed)) spreadFetch(_loadIfMounted);
    // Handed in on another device.
    if (!_busy && next.submissionRev > (prev?.submissionRev ?? 0) && !(_submission?.handedIn ?? false)) _load();
  }

  Future<bool> _confirm(List<ActivityItem> items) {
    final l10n = AppLocalizations.of(context);
    final answered = items.where((i) => _input(i.id!).touched(i)).length;
    final missing = items.length - answered;
    return confirm(
      context,
      title: l10n.examSubmitTitle,
      message: [
        l10n.examSubmitAnswered(answered, items.length),
        if (missing > 0) l10n.examSubmitMissing(missing),
        if (!(_exam?.allowRevise ?? false)) l10n.examSubmitFinal,
      ].join('\n'),
      confirmLabel: l10n.examSubmit,
    );
  }

  void _scrollToReceipt() {
    if (!_scroll.hasClients) return;
    final reduce = MediaQuery.disableAnimationsOf(context);
    unawaited(_scroll.animateTo(0, duration: reduce ? Duration.zero : const Duration(milliseconds: 250), curve: Curves.easeOut));
  }

  /// Whole-paper hand-in (S-EXAM-01). [auto]: the countdown ran out, no confirmation.
  Future<void> _submit({bool auto = false}) async {
    final a = _exam;
    if (a == null || _busy) return;
    // Already handed in and waiting: that one goes, not a second request.
    if (ref.read(outboxProvider)[_aid]?.pending ?? false) {
      unawaited(_outbox.flush());
      return;
    }
    final items = [
      for (final i in a.items)
        if (i.id != null) i,
    ];
    // T-QST-13: "Other" picked but left empty would not be sent, so a revision would silently keep the old answer.
    final emptyOther = items.indexWhere((i) => _input(i.id!).otherEmpty(i));
    if (!auto && emptyOther >= 0) {
      UToaster.of(context).show(AppLocalizations.of(context).examOtherEmpty(emptyOther + 1));
      return;
    }
    if (!auto && !await _confirm(items)) return;
    if (!mounted) return;
    final answers = <String, Answer>{
      for (final i in items)
        if (_input(i.id!).touched(i)) i.id!: _input(i.id!).answerFor(i),
    };
    _sentItems = answers.keys.toList();
    // The local copy is written before the hand-in goes out (it is what survives a failed or refused one).
    unawaited(_drafts.flush());
    setState(() {
      _busy = true;
      _error = null;
    });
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
        ),
        // Known offline: queue at once instead of spending the retry delays proving it (D1).
        retryDelays: (ref.read(onlineProvider).value ?? true) ? examSubmitRetryDelays : const [],
      );
      if (!mounted) return;
      // null: the server could not be reached. It is written down and goes out later; the notice at the
      // top says so, and the paper scrolls to it (likewise to the receipt when it did arrive).
      _scrollToReceipt();
      if (r is! SubmissionReceipt) return;
      setState(() {
        _submission = MySubmission(
          id: r.submissionId,
          status: _submission?.status == 'graded' ? 'graded' : 'submitted',
          startedAt: _submission?.startedAt,
          submittedAt: r.acceptedAt,
        );
        for (final e in answers.entries) {
          _mine[e.key] = MyAnswer(itemId: e.key, answer: e.value, rev: r.answers[e.key] ?? r.rev, submittedAt: r.acceptedAt);
        }
        _dirty = _written = false;
        _restored = false;
        _editing = false;
        _key = null;
      });
    } on AppError catch (e) {
      if (!mounted) return;
      setState(() => _error = e);
      if (e.code == 'live.errAlreadyAnswered') {
        // Handed in elsewhere and revising is off: show the paper as the server has it.
        _key = null;
        _dirty = false;
        unawaited(_drafts.clear());
        await _load();
      }
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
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

  void _timeUp() {
    final a = _exam;
    if (a == null || _autoTried || _busy) return;
    final handedIn = _submission?.handedIn ?? false;
    if (handedIn && !_editing) return;
    // Even a blank paper is handed in, so the attempt counts (S-EXAM-01).
    _autoTried = true;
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
      setState(() {
        _dirty = _written = false;
        _restored = false;
        _editing = false;
        _key = null;
        _error = null;
      });
      _load();
    } else if (next == SendState.reopened) {
      // The new time is mine to use: it hands itself in again when it runs out.
      _key = null;
      _autoTried = false;
      _load();
    } else if (next == SendState.refused || next == SendState.reset) {
      _key = null;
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
  Widget _item(BuildContext context, int index, ActivityItem item, {required bool canEdit, required bool showResult}) {
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (focused) {
        if (!focused) _drafts.syncRemote();
      },
      child: _itemCard(context, index, item, canEdit: canEdit, showResult: showResult),
    );
  }

  Widget _itemCard(BuildContext context, int index, ActivityItem item, {required bool canEdit, required bool showResult}) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final input = _input(item.id!);
    final mine = _mine[item.id];
    final fieldError = _fieldError(l10n, item.id!);
    return UCard(
      key: ValueKey('exam-item-$index'),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text([l10n.actItemNo(index + 1), actTypeLabel(l10n, item.type)].join(' · '), style: theme.textTheme.labelLarge),
              ),
              Text(
                showResult && mine?.score != null
                    ? examScoreOf(l10n, mine!.score, item.points)
                    : l10n.examPointsValue(formatScore(item.points)),
                key: ValueKey(_k(index, 'exam-item-score')),
                style: theme.textTheme.labelLarge?.copyWith(color: showResult ? theme.colorScheme.primary : null),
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
              expected: showResult ? item.expected : null,
              onChanged: () => _changed(() {}),
            )
          else if (item.isHotspot && item.mediaFileId != null) ...[
            if (canEdit) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(l10n.hotspotTapHint)),
            HotspotImage(
              key: ValueKey(_k(index, 'exam-hotspot')),
              fileId: item.mediaFileId!,
              mine: canEdit ? input.point : (mine?.answer.point ?? input.point),
              regions: showResult ? item.hotspot?.regions ?? const [] : const [],
              onTap: canEdit && !_busy ? (p, _) => _changed(() => input.point = p) : null,
            ),
          ] else if (item.isChoice) ...[
            for (var i = 0; i < item.options.length; i++)
              _ExamOptionTile(
                key: ValueKey(_k(index, 'exam-option-$i')),
                caption: optionCaption(item.options[i].label, i),
                option: item.options[i],
                multi: item.type == 'multi',
                selected: input.chosen.contains(item.options[i].id),
                showCorrect: showResult,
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
                          key: ValueKey(_k(index, 'exam-answer-other')),
                          controller: input.otherText,
                          enabled: !_busy,
                          maxLength: 200,
                          hint: l10n.liveOtherHint,
                          boxed: true,
                          onChanged: (_) => _changed(() {}),
                        )
                      : Text(input.otherText.text, key: ValueKey(_k(index, 'exam-my-other'))),
                ),
            ],
          ] else if (item.isImage) ...[
            if (canEdit)
              ImageUploadField(
                key: ValueKey('exam-upload-${item.id}'),
                courseId: widget.courseId,
                purpose: UploadPurpose.answerImage,
                fileId: input.fileId,
                enabled: !_busy,
                keyPrefix: _k(index, 'exam-image'),
                label: l10n.liveUploadImage,
                onChanged: (id) => _changed(() => input.fileId = id),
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
            const SizedBox(height: 8),
            if (canEdit)
              UTextField(
                key: ValueKey(_k(index, 'exam-note')),
                controller: input.note,
                enabled: !_busy,
                maxLength: item.maxChars ?? 1000,
                label: l10n.liveImageNote,
                boxed: true,
                onChanged: (_) => _changed(() {}),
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
              boxed: true,
              onChanged: (_) => _changed(() {}),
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
          if (showResult && item.isKeyedText)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                l10n.examKeyShown(item.textKeyAnswers.join(' / ')),
                key: ValueKey(_k(index, 'exam-text-key')),
                style: theme.textTheme.bodyMedium?.copyWith(color: context.appColors.success),
              ),
            ),
          if (showResult && item.explanationFileId != null) ...[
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
    final liveState = ref.watch(liveProvider(widget.courseId));
    ref.listen<LiveActivity?>(liveProvider(widget.courseId).select((s) => s.activities[_aid]), _onLive);
    // My score moved (a grade, a correction, the results shown): the server hints only once I may see scores (docs/02-SDD.md 9.4.5).
    ref.listen<int?>(liveProvider(widget.courseId).select((s) => s.changedRevision['grades']), (prev, next) {
      if (next == null || next == prev) return;
      final named = ref.read(liveProvider(widget.courseId)).changedId['grades'] ?? '';
      if (named.isEmpty || named == _aid) spreadFetch(_loadIfMounted);
    });
    // T-EXAM-14: my window changed or my make-up began (a student only gets their own).
    ref.listen<int?>(liveProvider(widget.courseId).select((s) => s.examWindows[_aid]?.serial), (_, n) {
      if (n != null) _load();
    });
    ref.listen<SendState?>(outboxProvider.select((m) => m[_aid]?.state), _onSent);
    // SDD §22.32.5: the server asked for a newer App (opening the paper or reporting proctoring events).
    ref.listen<AppUpdateSignal?>(appUpdateRequiredProvider, (_, n) {
      if (n != null) unawaited(showAppUpdateDialog(context, ref, minVersion: n.minVersion));
    });
    if (_needsUpdate) return _updateCard(context);
    final a = _exam;
    if (a == null) {
      return _loadError == null
          ? const ULoading()
          : Column(
              children: [
                // Started again without a connection: a hand-in still waiting is said here too.
                OutboxNotices(targetId: _aid, padding: const EdgeInsets.fromLTRB(16, 12, 16, 0)),
                Expanded(
                  child: ErrorView(error: _loadError!, describe: ErrorCodeMapper.describe, onRetry: () => _load(initial: true)),
                ),
              ],
            );
    }
    final live = liveState.activities[_aid];
    final phase = live?.phase ?? a.status;
    // T-EXAM-14 (SDD §22.32.3): my own deadline — the class's plus my extension, or my make-up's end.
    final endsAt = live?.myWindowState != null ? live!.myEndsAt : (a.myWindow != null ? a.myEndsAt : (live?.endsAt ?? a.endsAt));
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
    final allowRevise = live?.allowRevise ?? a.allowRevise;
    final open = phase == 'open';
    final timeUp = endsAt != null && liveState.serverNow() > endsAt;
    final sub = _submission;
    final handedIn = sub?.handedIn ?? false;
    final canEdit = open && !timeUp && (!handedIn || _editing);
    final showResult = revealed && phase == 'closed';
    final online = ref.watch(onlineProvider).value ?? true;
    final pending = ref.watch(outboxProvider.select((m) => m[_aid]?.pending ?? false));
    ref.listen<AsyncValue<bool>>(onlineProvider, (prev, next) {
      if (next.value == true && prev?.value == false) _monitor?.onOnline();
    });
    // T-EXAM-11 / S-EXAM-03: only an exam with proctoring on, only after the student accepted the notice,
    // and only while the paper can be answered.
    final runNo = live?.runNo ?? a.runNo;
    final monitorOn = a.exam?.monitor == true;
    final gate = monitorOn && canEdit && _acked != '$_userId:$runNo';
    final monitoring = monitorOn && canEdit && !gate;
    _desktop?.answering(this, canEdit);
    // SDD §22.28: the Web asks for full screen on starting to answer and offers it again while it is left.
    final fullscreen = monitorOn && a.exam?.monitorFullscreen == true;
    if (monitoring != (_monitor != null) || (monitoring && _monitor?.runNo != runNo)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _syncMonitor(monitoring, runNo);
      });
    }
    final items = [
      for (final i in a.items)
        if (i.id != null) i,
    ];
    final answering = open && (!handedIn || _editing);

    // The paper scrolls under a pinned strip: time left and how many items have an answer stay in view.
    return ExamTextInput(
      child: _PaperFrame(
        bar: answering
            ? _AnswerBar(
                countdown: endsAt == null
                    ? null
                    : Countdown(
                        key: ValueKey('exam-cd-$endsAt'),
                        endsAt: endsAt,
                        offsetMs: liveState.offsetMs,
                        style: theme.textTheme.titleLarge,
                        urgentWithin: const Duration(minutes: 5),
                        urgentColor: context.appColors.brick,
                        urgentLabel: l10n.examTimeLow,
                        semanticsLabel: l10n.examTimeLeftSemantics,
                        announcements: [
                          CountdownAnnouncement(const Duration(minutes: 5), l10n.examTimeLeftFiveMin),
                          CountdownAnnouncement(const Duration(minutes: 1), l10n.examTimeLeftOneMin),
                        ],
                        onDone: _timeUp,
                      ),
                progress: gate ? null : l10n.examAnswerProgress(items.where((i) => _input(i.id!).touched(i)).length, items.length),
                draft: gate ? null : _drafts.status,
              )
            : null,
        child: SingleChildScrollView(
          controller: _scroll,
          padding: const EdgeInsets.all(16),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // SDD §22.68: FLAG_SECURE, the app-switcher cover and the native reports, only on a monitored paper
                // while it can be answered (after the notice).
                NativeExamGuard(active: monitoring),
                Text(a.title, textAlign: TextAlign.center, style: theme.textTheme.titleLarge),
                const SizedBox(height: 8),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    PaperTag(
                      [l10n.examKindCount(a.itemsPerStudent ?? items.length), l10n.examTotalPoints(formatScore(a.totalPoints))].join(' · '),
                      key: const ValueKey('exam-chip'),
                    ),
                    if (open && myState == 'makeup') PaperTag(l10n.examMakeupTag, key: const ValueKey('exam-makeup-tag')),
                  ],
                ),
                // T-EXAM-14: the extension-included note, or on an untimed exam how long I may go on after the teacher ends it.
                if (open && (!handedIn || _editing) && extraSec != null && extraSec > 0 && (myState == 'class' || myState == 'extended'))
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      endsAt == null ? l10n.examExtraAfterEnd(_minutes(extraSec)) : l10n.examExtraIncluded(_minutes(extraSec)),
                      key: const ValueKey('exam-extra-note'),
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
                if (handedIn && !_editing)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: SubmittedReceipt(
                      title: sub?.submittedAt != null ? l10n.examSubmittedAt(clockTime(sub!.submittedAt!)) : l10n.examStatusSubmitted,
                      titleKey: const ValueKey('exam-submitted'),
                      note: l10n.examHandedInNote,
                    ),
                  ),
                OutboxNotices(targetId: _aid, padding: const EdgeInsets.only(top: 8)),
                if (pendingMakeup) _makeupCard(context, makeupStartsAt),
                if (endedForMe) _timeUpCard(context, handedIn: handedIn),
                if (open && (!handedIn || _editing) && !gate)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: ExamProtectionRow(monitorOn: monitorOn, fullscreen: fullscreen),
                  ),
                if (monitoring && fullscreen && kIsWeb && browserFullscreenSupported) _fullscreenPrompt(context),
                if (_restored && canEdit)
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
                  UCard(
                    key: const ValueKey('exam-result'),
                    color: context.appColors.accentSoft,
                    margin: const EdgeInsets.only(top: 12),
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(l10n.examMyScore, textAlign: TextAlign.center, style: theme.textTheme.labelLarge),
                        Text(
                          examScoreOf(l10n, sub!.totalScore, a.totalPoints),
                          key: const ValueKey('exam-total-score'),
                          textAlign: TextAlign.center,
                          style: theme.textTheme.headlineMedium,
                        ),
                        Text(
                          l10n.examScoreBreakdown(formatScore(sub.autoScore ?? 0), formatScore(sub.manualScore ?? 0)),
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodyMedium,
                        ),
                      ],
                    ),
                  ),
                // SDD §22.58: what a correction did to my score.
                if (showResult)
                  MyCorrectionsCard(courseId: widget.courseId, activityId: _aid, itemIds: [for (final i in items) i.id ?? '']),
                if (gate)
                  _monitorGate(context, runNo, fullscreen: fullscreen)
                else ...[
                  const SizedBox(height: 16),
                  for (var i = 0; i < items.length; i++) _item(context, i, items[i], canEdit: canEdit, showResult: showResult),
                  if (!open && !showResult && !endedForMe && !pendingMakeup)
                    Text(
                      handedIn
                          ? l10n.examAwaitReveal
                          : (phase == 'closed' || settlingStatuses.contains(phase) ? l10n.examNotHandedIn : actStatusLabel(l10n, phase)),
                      key: const ValueKey('exam-closed'),
                      textAlign: TextAlign.center,
                    )
                  else if (open && timeUp && !handedIn && !_busy)
                    Text(l10n.err_live_errTimeUp, key: const ValueKey('exam-time-up'), textAlign: TextAlign.center),
                  ErrorBanner(error: _error),
                  if (canEdit) ...[
                    if (!online) Text(l10n.liveOfflineNotice, key: const ValueKey('offline'), textAlign: TextAlign.center),
                    const SizedBox(height: 8),
                    SubmitButton(
                      key: const ValueKey('exam-submit'),
                      // Waiting in the outbox: the button says so and sends now instead of queuing a second copy.
                      label: pending ? l10n.outboxRetryNow : (_editing ? l10n.liveSubmitRevision : l10n.examSubmit),
                      busy: _busy,
                      // Offline still presses (D1): the paper goes into the outbox and out when the connection returns.
                      onPressed: pending ? () => unawaited(_outbox.flush()) : () => _submit(),
                    ),
                    if (_editing)
                      UButton.quiet(
                        key: const ValueKey('exam-cancel-revise'),
                        onPressed: _busy
                            ? null
                            : () {
                                unawaited(_drafts.clear());
                                unawaited(_outbox.discard(_aid));
                                setState(() {
                                  _editing = false;
                                  _dirty = false;
                                  _restored = false;
                                  for (final i in _inputs.values) {
                                    i.clear();
                                  }
                                  for (final m in _mine.values) {
                                    _input(m.itemId).fill(m.answer);
                                  }
                                });
                              },
                        label: Text(l10n.cancel),
                      ),
                  ] else if (handedIn && open && !timeUp && allowRevise)
                    UButton.secondary(
                      key: const ValueKey('exam-revise'),
                      onPressed: () => setState(() {
                        _editing = true;
                        _autoTried = false;
                      }),
                      icon: AppIcons.pencil,
                      label: Text(l10n.liveRevise),
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  static int _minutes(int sec) => (sec / 60).ceil();

  /// 426: the paper does not open in this App version (SDD §22.32.5).
  Widget _updateCard(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: UCard(
            key: const ValueKey('exam-update-required'),
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(l10n.appUpdateCard, textAlign: TextAlign.center, style: theme.textTheme.titleMedium),
                if (_minVersion != null)
                  Text(l10n.appUpdateMinVersion(_minVersion!), textAlign: TextAlign.center, style: theme.textTheme.bodyMedium),
                const SizedBox(height: 12),
                UButton(
                  key: const ValueKey('exam-update-show'),
                  onPressed: () => showAppUpdateDialog(context, ref, minVersion: _minVersion),
                  icon: AppIcons.download,
                  label: Text(l10n.appUpdateShow),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// T-EXAM-14: my make-up has not begun — when it does (no paper, no countdown before then).
  Widget _makeupCard(BuildContext context, int startsAt) {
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
          Text(l10n.examMakeupStartsAt(taipeiText(startsAt)), key: const ValueKey('exam-makeup-starts')),
          const SizedBox(height: 4),
          Text(l10n.examMakeupHint, style: theme.textTheme.bodyMedium),
        ],
      ),
    );
  }

  /// T-EXAM-14: my time is over (not an error): others may still be writing; results come later.
  Widget _timeUpCard(BuildContext context, {required bool handedIn}) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return UCard(
      key: const ValueKey('exam-time-up-card'),
      margin: const EdgeInsets.only(top: 16),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(AppIcons.clock, size: 20, color: theme.colorScheme.primary),
              const SizedBox(width: 8),
              Expanded(child: Text(l10n.examTimeUpTitle, style: theme.textTheme.titleMedium)),
            ],
          ),
          const SizedBox(height: 8),
          Text(handedIn ? l10n.examAwaitReveal : l10n.examTimeUpNotHandedIn),
        ],
      ),
    );
  }

  /// Web, an exam that asks for full screen and is not in it (left, or reloaded): one line and the way back in.
  Widget _fullscreenPrompt(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return ValueListenableBuilder<bool>(
      valueListenable: browserFullscreen,
      builder: (context, full, _) => full
          ? const SizedBox.shrink()
          : Padding(
              key: const ValueKey('exam-fullscreen-prompt'),
              padding: const EdgeInsets.only(top: 8),
              child: Wrap(
                alignment: WrapAlignment.center,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                children: [
                  Text(l10n.examFullscreenNeeded, style: Theme.of(context).textTheme.bodyMedium),
                  UButton(
                    key: const ValueKey('exam-fullscreen-enter'),
                    variant: UButtonVariant.secondary,
                    onPressed: enterBrowserFullscreen,
                    icon: AppIcons.maximize,
                    label: Text(l10n.examFullscreenEnter),
                  ),
                ],
              ),
            ),
    );
  }

  /// T-EXAM-11: before the paper shows, what proctoring records; accepting starts it (and the paper, in full screen on
  /// the Web when the exam asks for it: the tap is what lets the browser enter it).
  Widget _monitorGate(BuildContext context, int runNo, {required bool fullscreen}) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return UCard(
      key: const ValueKey('exam-monitor-gate'),
      margin: const EdgeInsets.only(top: 16),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(AppIcons.eye, size: 20, color: theme.colorScheme.primary),
              const SizedBox(width: 8),
              Expanded(child: Text(l10n.examMonitorGateTitle, style: theme.textTheme.titleMedium)),
            ],
          ),
          const SizedBox(height: 8),
          Text(l10n.examMonitorGateIntro),
          const SizedBox(height: 8),
          for (final line in examMonitorLines(l10n, fullscreen: fullscreen))
            Padding(padding: const EdgeInsets.only(bottom: 4), child: Text('• $line')),
          const SizedBox(height: 4),
          Text(l10n.examMonitorGateNoAction, style: theme.textTheme.bodyMedium),
          const SizedBox(height: 12),
          UButton(
            key: const ValueKey('exam-monitor-accept'),
            onPressed: () {
              if (fullscreen) enterBrowserFullscreen();
              final who = '$_userId:$runNo';
              setState(() => _acked = who);
              unawaited(ref.read(examMonitorStoreProvider).acknowledge(_aid, _userId, runNo));
            },
            icon: AppIcons.chevronRight,
            label: Text(l10n.examMonitorGateAccept),
          ),
        ],
      ),
    );
  }
}

/// A paper under an optional pinned [bar]; the paper is top-aligned (a short paper does not float mid-screen).
class _PaperFrame extends StatelessWidget {
  const _PaperFrame({required this.bar, required this.child});

  final Widget? bar;
  final Widget child;

  @override
  Widget build(BuildContext context) => OneSideOfFold(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ?bar,
        Expanded(
          child: Align(alignment: Alignment.topCenter, child: child),
        ),
      ],
    ),
  );
}

/// hh:mm of the local time [ms] (the indicator changes once a minute, so a screen reader is not told at every save).
String _hourMinute(int ms) {
  final t = DateTime.fromMillisecondsSinceEpoch(ms);
  return '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
}

/// Pinned under the app bar while the paper can be answered: time left (brick in the last minutes) and
/// the answered count (x / y), on the paper ground above a hairline.
class _AnswerBar extends StatelessWidget {
  const _AnswerBar({required this.countdown, required this.progress, this.draft});

  final Widget? countdown;
  final String? progress;

  /// The local backup: "saved hh:mm", or a warning when this device could not keep the answers.
  final ValueListenable<DraftStatus>? draft;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    return DecoratedBox(
      key: const ValueKey('exam-answer-bar'),
      decoration: BoxDecoration(
        color: c.paper,
        border: Border(
          bottom: BorderSide(color: c.line, width: context.ui.lineWidth),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 16,
          runSpacing: 4,
          children: [
            if (countdown != null)
              Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(l10n.examTimeLeft, style: theme.textTheme.labelMedium?.copyWith(color: c.inkSoft)),
                  countdown!,
                ],
              ),
            if (progress != null)
              Text(
                progress!,
                key: const ValueKey('exam-answered-count'),
                style: theme.textTheme.labelLarge?.copyWith(color: c.inkSoft),
              ),
            if (draft != null)
              ValueListenableBuilder<DraftStatus>(
                valueListenable: draft!,
                builder: (context, st, _) {
                  if (st.failed) {
                    return Semantics(
                      liveRegion: true,
                      child: Row(
                        key: const ValueKey('exam-draft-failed'),
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(AppIcons.circleAlert, size: 16, color: c.brick),
                          const SizedBox(width: 4),
                          Text(l10n.examDraftSaveFailed, style: theme.textTheme.labelMedium?.copyWith(color: c.brick)),
                        ],
                      ),
                    );
                  }
                  final at = st.savedAt;
                  // Its line is kept from the start: appearing on the first answer, it moved the options under the finger.
                  if (at == null) {
                    return ExcludeSemantics(
                      child: Visibility.maintain(
                        visible: false,
                        child: Text(l10n.examDraftSavedAt('00:00'), style: theme.textTheme.labelMedium),
                      ),
                    );
                  }
                  return Semantics(
                    liveRegion: true,
                    child: Text(
                      l10n.examDraftSavedAt(_hourMinute(at)),
                      key: const ValueKey('exam-draft-saved'),
                      style: theme.textTheme.labelMedium?.copyWith(color: c.inkSoft),
                    ),
                  );
                },
              ),
          ],
        ),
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
    return UCard(
      margin: const EdgeInsets.symmetric(vertical: 4),
      color: selected ? c.accentSoft : (onTap == null ? c.paper : null),
      child: URow(
        onTap: onTap,
        leading: Icon(
          multi ? (selected ? AppIcons.squareCheck : AppIcons.square) : (selected ? AppIcons.circleDot : AppIcons.circle),
          color: selected ? c.accent : (readOnly ? c.muted : null),
        ),
        title: option.mediaFileId == null
            ? MathText(caption)
            : Row(
                children: [
                  Flexible(child: MathText(caption)),
                  const SizedBox(width: 8),
                  MediaImage(fileId: option.mediaFileId!, height: 48),
                ],
              ),
        trailing: correct ? Icon(AppIcons.circleCheck, color: c.success) : null,
      ),
    );
  }
}
