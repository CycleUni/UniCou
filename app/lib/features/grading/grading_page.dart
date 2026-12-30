import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/realtime/changed_reader.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/realtime/live_state.dart' show ContentEvent;
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_card.dart';
import '../../shared/math/math_text.dart';
import '../../shared/paper/rule_divider.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../../shared/widgets/empty_view.dart';
import '../../shared/widgets/error_view.dart';
import '../../shared/widgets/page_column.dart';
import '../activities/activities_repository.dart';
import '../activities/activity_labels.dart';
import '../activities/activity_models.dart';
import '../activities/activity_page_nav.dart';
import '../activities/media_image.dart';
import '../ai_changes/ai_mark.dart';
import '../clustering/cluster_grading.dart';
import '../exam/exam_models.dart';
import '../exam/exam_repository.dart';
import '../question_types/numeric.dart';
import 'grading_live.dart';
import 'score_row.dart';

/// T-EXAM-05 grading (`/courses/{cid}/activities/{aid}/grading`) of a settled exam: a whole class per item
/// (one item for the whole class at once, saved with `grades:bulk`) or one student at a time (per student, one PATCH per answer).
/// Scores may carry two decimals and never exceed the item's points; every grade is guarded by its
/// `grade_rev`, so a grade someone else changed meanwhile is reported and reloaded instead of overwritten.
class GradingPage extends ConsumerStatefulWidget {
  const GradingPage({super.key, required this.courseId, required this.activityId, this.initialUserId, this.initialItemId});
  final String courseId;
  final String activityId;

  /// Opens straight on this student (from the statistics page).
  final String? initialUserId;

  /// Opens straight on this question (`?item=`), when it is graded by hand.
  final String? initialItemId;

  @override
  ConsumerState<GradingPage> createState() => _GradingPageState();
}

class _GradingPageState extends ConsumerState<GradingPage> {
  Activity? _activity;
  List<ExamStudentScore> _students = const [];
  Object? _loadError;

  /// `item` / `student`.
  late String _mode = widget.initialUserId == null ? 'item' : 'student';
  String? _itemId;
  late String? _userId = widget.initialUserId;

  List<GradeEntry> _rows = const [];
  bool _loadingRows = false;

  /// Counts [_loadRows]: the answer to any but the latest changes nothing.
  int _rowsLoad = 0;
  Object? _rowsError;
  final Map<String, TextEditingController> _scores = {};

  /// Open items graded by groups of similar answers (SDD §22.54.2).
  bool _grouped = false;

  /// Fields the teacher typed in; a group score never overwrites them.
  final Set<String> _typed = {};

  /// Server validation per response id (`exam.validation.*`).
  final Map<String, String> _serverErrors = {};
  bool _saving = false;
  Object? _error;
  String? _notice;

  /// Last known paper total of the student being graded (from the grade results).
  double? _studentTotal;

  /// Rows being edited that another grader graded meanwhile, by response id (docs/02-SDD.md 9.4.5): the row keeps the typed score
  /// and the old `grade_rev` (saving still meets the 409), and shows what they gave.
  final Map<String, GradeUpdate> _theirs = {};

  /// "Synced N grades from another grader", a live region; cleared when the rows are read again.
  String? _liveNote;

  /// Reads the rows again on a `exam_grading` hint (a bulk grade, a key change, a correction): at most once per gap, merged into
  /// the rows on screen without touching what is being typed.
  late final ChangedReader _reader = ChangedReader(_mergeFetch, active: () => mounted);
  StreamSubscription<ContentEvent>? _sub;
  bool _refetchAfterSave = false;

  /// How many scores are unsaved. Typing changes this and the field itself, never the whole page.
  final _unsaved = ValueNotifier<int>(0);

  /// The score rows built right now: the list builds only those near the screen.
  final Map<String, ScoreRowState> _built = {};
  final _list = GlobalKey();
  final _saveFocus = FocusNode(debugLabel: 'grading save', canRequestFocus: false, skipTraversal: true);

  /// The latest [_goTo]; an earlier one still scrolling gives up.
  int _going = 0;

  String get _aid => widget.activityId;
  ExamRepository get _repo => ref.read(examRepositoryProvider);

  @override
  void initState() {
    super.initState();
    _load();
    // Another grader's single grade arrives as a small row event and is applied in place (grade_rev decides).
    _sub = ref
        .read(liveProvider(widget.courseId).notifier)
        .events
        .map(ContentEvent.parse)
        .where((e) => e != null && e.type == 'grade.changed')
        .cast<ContentEvent>()
        .listen(_onGradeEvent);
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    _reader.dispose();
    for (final c in _scores.values) {
      c.dispose();
    }
    _unsaved.dispose();
    _saveFocus.dispose();
    super.dispose();
  }

  List<ActivityItem> get _manualItems => [
    for (final i in _activity?.items ?? const <ActivityItem>[])
      if (i.isManual && i.id != null) i,
  ];

  List<ExamStudentScore> get _handedIn => [
    for (final s in _students)
      if (s.submissionId != null) s,
  ];

  ActivityItem? _itemOf(String id) {
    for (final i in _activity?.items ?? const <ActivityItem>[]) {
      if (i.id == id) return i;
    }
    return null;
  }

  Future<void> _load() async {
    setState(() => _loadError = null);
    try {
      final a = await ref.read(activitiesRepositoryProvider).get(_aid);
      var students = const <ExamStudentScore>[];
      if (a.status == 'closed') {
        try {
          students = (await _repo.stats(_aid)).students;
        } on Object {
          // Per-item grading still works; the student picker stays empty.
        }
      }
      if (!mounted) return;
      setState(() {
        _activity = a;
        _students = students;
        _itemId ??= _manualItems.any((i) => i.id == widget.initialItemId)
            ? widget.initialItemId
            : (_manualItems.isEmpty ? null : _manualItems.first.id);
        _userId ??= _handedIn.isEmpty ? null : _handedIn.first.userId;
      });
      if (a.status == 'closed') await _loadRows();
    } on Object catch (e) {
      if (mounted) setState(() => _loadError = e);
    }
  }

  Future<void> _loadRows() async {
    final load = ++_rowsLoad;
    final item = _mode == 'item' ? _itemId : null;
    final user = _mode == 'student' ? _userId : null;
    if (item == null && user == null) {
      setState(() {
        _rows = const [];
        _loadingRows = false;
        _rowsError = null;
      });
      _recount();
      return;
    }
    setState(() {
      _loadingRows = true;
      _rowsError = null;
      // The rows of before go at once, or Save would still send them. Their controllers stay until new rows replace them.
      _rows = const [];
      _serverErrors.clear();
      _typed.clear();
      _theirs.clear();
      _liveNote = null;
    });
    _recount();
    try {
      final rows = await _repo.responses(_aid, item: item, user: user);
      if (!mounted || load != _rowsLoad) return;
      setState(() {
        _rows = rows;
        for (final c in _scores.values) {
          c.dispose();
        }
        _scores
          ..clear()
          ..addAll({for (final r in rows) r.responseId: TextEditingController(text: r.score == null ? '' : formatScore(r.score))});
      });
      _recount();
    } on Object catch (e) {
      if (mounted && load == _rowsLoad) setState(() => _rowsError = e);
    } finally {
      if (mounted && load == _rowsLoad) setState(() => _loadingRows = false);
    }
  }

  ({double? value, String? error}) _parsed(GradeEntry r) => parseScore(_scores[r.responseId]?.text ?? '', max: _itemOf(r.itemId)?.points);

  bool _isDirty(GradeEntry r) {
    final item = _itemOf(r.itemId);
    if (item == null || !item.isManual) return false;
    final p = _parsed(r);
    if (p.error != null) return true;
    // An automatic score (T-EXAM-07) is a saved value too: only an edited score is unsaved.
    return p.value != r.score;
  }

  List<GradeEntry> get _dirtyRows => [
    for (final r in _rows)
      if (_isDirty(r)) r,
  ];

  void _recount() => _unsaved.value = _dirtyRows.length;

  /// The teacher set the score of [id].
  void _scoreChanged(String id) {
    _typed.add(id);
    if (_serverErrors.containsKey(id)) setState(() => _serverErrors.remove(id));
    _recount();
  }

  /// The rows in the order they are listed.
  List<GradeEntry> get _shown {
    if (_mode == 'item') return _rows;
    final items = _activity?.items ?? const <ActivityItem>[];
    int at(GradeEntry r) => items.indexWhere((i) => i.id == r.itemId);
    return [..._rows]..sort((x, y) => at(x).compareTo(at(y)));
  }

  /// The answers are listed in groups instead of one by one.
  bool get _inGroups {
    final id = _itemId;
    return _mode == 'item' && _grouped && id != null && _canGroup(_itemOf(id));
  }

  /// The scores that can be typed, top to bottom; in groups, those on screen (a closed group shows none).
  List<String> get _order {
    if (!_inGroups) {
      return [
        for (final r in _shown)
          if (_itemOf(r.itemId)?.isManual ?? false) r.responseId,
      ];
    }
    final top = {for (final e in _built.entries) e.key: e.value.score.rect.top};
    return top.keys.toList()..sort((a, b) => top[a]!.compareTo(top[b]!));
  }

  /// Enter and Tab in a score. After the last one Enter goes to Save.
  bool _step(String id, {required bool back, required bool enter}) {
    final order = _order;
    final to = order.indexOf(id) + (back ? -1 : 1);
    if (to >= 0 && to < order.length) {
      unawaited(_goTo(order[to]));
      return true;
    }
    if (enter && !back) {
      final save = _saveFocus.descendants.where((n) => n.canRequestFocus).firstOrNull;
      if (save != null) {
        save.requestFocus();
      } else if (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS) {
        // Nothing to save: "done" puts the phone's keyboard away.
        FocusManager.instance.primaryFocus?.unfocus();
      }
    }
    return false;
  }

  /// Puts the cursor in the score of [id], scrolled into view. A row far away is not built yet, and how far is not known (the
  /// answers differ in height), so the list is walked a screen at a time until it is there.
  Future<void> _goTo(String id) async {
    final going = ++_going;
    if (_inGroups && !_built.containsKey(id)) {
      // In a closed group: the plain list has every score.
      setState(() => _grouped = false);
      await _frame();
    } else if (SchedulerBinding.instance.hasScheduledFrame && !(_built[id]?.score.canRequestFocus ?? false)) {
      await _frame();
    }
    if (_inGroups) {
      final at = _built[id];
      if (at == null || !at.mounted) return;
      await Scrollable.ensureVisible(at.score.context!, alignment: 0.5);
      at.take();
      return;
    }
    final index = _shown.indexWhere((r) => r.responseId == id);
    while (mounted && going == _going && index >= 0) {
      final list = _list.currentContext;
      final sliver = list?.findRenderObject();
      if (list == null || !list.mounted || sliver is! RenderSliverMultiBoxAdaptor) return;
      final p = Scrollable.of(list).position;
      final first = sliver.firstChild;
      final last = sliver.lastChild;
      final up = first != null && index < sliver.indexOf(first);
      if (first != null && !up && index <= sliver.indexOf(last!)) {
        RenderBox? row = first;
        while (row != null && sliver.indexOf(row) != index) {
          row = sliver.childAfter(row);
        }
        // The whole row where it fits, else the end of it, where the score is.
        await p.ensureVisible(row!, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart);
        await p.ensureVisible(row, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
        _built[id]?.take();
        return;
      }
      final to = (p.pixels + (up ? -1 : 1) * p.viewportDimension).clamp(p.minScrollExtent, p.maxScrollExtent);
      if (to == p.pixels) return;
      p.jumpTo(to);
      await _frame();
    }
  }

  static Future<void> _frame() => WidgetsBinding.instance.endOfFrame;

  /// Leaving a page of unsaved grades asks first.
  Future<bool> _canLeave() async {
    if (_dirtyRows.isEmpty) return true;
    final l10n = AppLocalizations.of(context);
    return confirm(context, title: l10n.gradingUnsavedTitle, message: l10n.gradingUnsavedMessage, confirmLabel: l10n.gradingDiscard);
  }

  Future<void> _switch(VoidCallback f) async {
    if (!await _canLeave() || !mounted) return;
    setState(() {
      f();
      _notice = null;
      _error = null;
      _studentTotal = null;
    });
    await _loadRows();
  }

  void _onGradeEvent(ContentEvent e) {
    if (!mounted || _loadingRows) return;
    // Our own save in flight: its result (or the conflict reload) is the truth, the echo would only look like someone else.
    final me = ref.read(authStateProvider.select((a) => a is SignedIn ? a.userId : null));
    if (_saving && e.authorId != null && e.authorId == me) return;
    _fold(GradeUpdate.fromEvent(e, activityId: _aid));
  }

  /// Reads the rows of what is on screen and folds them in like events: only newer `grade_rev`, never over a row being edited.
  Future<void> _mergeFetch() async {
    if (_activity?.status != 'closed') return;
    if (_saving || _loadingRows) {
      _refetchAfterSave = true;
      return;
    }
    final item = _mode == 'item' ? _itemId : null;
    final user = _mode == 'student' ? _userId : null;
    if (item == null && user == null) return;
    try {
      final fresh = await _repo.responses(_aid, item: item, user: user);
      // The screen moved to another item or student meanwhile: those rows are not these.
      if (!mounted || (_mode == 'item' ? _itemId : _userId) != (item ?? user) || _saving) return;
      _fold([for (final r in fresh) GradeUpdate.fromEntry(r)]);
    } on Object {
      // A quiet read: the rows on screen stay; the next hint or the reload button tries again.
    }
  }

  void _fold(List<GradeUpdate> updates) {
    if (updates.isEmpty) return;
    final m = mergeGrades(_rows, updates, isDirty: _isDirty);
    if (!m.changed) return;
    final l10n = AppLocalizations.of(context);
    setState(() {
      _rows = m.rows;
      for (final id in m.applied) {
        final r = m.rows.firstWhere((x) => x.responseId == id);
        _scores[id]?.text = r.score == null ? '' : formatScore(r.score);
        _typed.remove(id);
        _serverErrors.remove(id);
        _theirs.remove(id);
      }
      _theirs.addAll(m.held);
      for (final u in updates) {
        if (_mode == 'student' && u.userId == _userId && u.totalScore != null) _studentTotal = u.totalScore;
      }
      if (m.applied.isNotEmpty) _liveNote = l10n.gradingSynced(m.applied.length);
    });
    _recount();
    final note = m.held.isNotEmpty ? l10n.gradingTheirsAnnounce(m.held.length) : _liveNote;
    if (note != null) unawaited(SemanticsService.sendAnnouncement(View.of(context), note, Directionality.of(context)));
  }

  /// Takes their grade for a row that was held back (the grader chose it).
  void _useTheirs(GradeEntry r) {
    final u = _theirs[r.responseId];
    if (u == null) return;
    setState(() {
      _rows = [
        for (final x in _rows)
          x.responseId == r.responseId ? x.withGrade(score: u.score, gradeRev: u.gradeRev, gradedBy: u.gradedBy, gradedAt: u.gradedAt) : x,
      ];
      _scores[r.responseId]?.text = u.score == null ? '' : formatScore(u.score);
      _typed.remove(r.responseId);
      _serverErrors.remove(r.responseId);
      _theirs.remove(r.responseId);
    });
    _recount();
  }

  void _applyResult(GradeResult g) {
    _theirs.remove(g.responseId);
    _rows = [
      for (final r in _rows)
        r.responseId == g.responseId ? r.withGrade(score: g.score, gradeRev: g.gradeRev, gradedBy: g.gradedBy, gradedAt: g.gradedAt) : r,
    ];
    _scores[g.responseId]?.text = g.score == null ? '' : formatScore(g.score);
  }

  /// [fromKeys]: the cursor goes back to the score it was in (the fields are switched off meanwhile).
  Future<void> _save({bool fromKeys = false}) async {
    if (_saving) return;
    final l10n = AppLocalizations.of(context);
    final dirty = _dirtyRows;
    if (dirty.isEmpty) return;
    // It may be far off screen: go there rather than leave the button dead without a reason in sight.
    final invalid = _shown.where((r) => dirty.contains(r) && _parsed(r).error != null).firstOrNull;
    if (invalid != null) return _goTo(invalid.responseId);
    final typing = !fromKeys ? null : _built.entries.where((e) => e.value.score.hasFocus).firstOrNull?.key;
    setState(() {
      _saving = true;
      _error = null;
      _notice = null;
      _serverErrors.clear();
    });
    var conflicts = 0;
    var saved = 0;
    try {
      if (_mode == 'item') {
        for (var start = 0; start < dirty.length; start += gradesBulkMax) {
          final chunk = dirty.sublist(start, (start + gradesBulkMax).clamp(0, dirty.length));
          try {
            final res = await _repo.bulkGrade(
              _aid,
              itemId: _itemId!,
              grades: [for (final r in chunk) (responseId: r.responseId, score: _parsed(r).value, rev: r.gradeRev)],
            );
            if (!mounted) return;
            setState(() => res.results.forEach(_applyResult));
            saved += res.updated;
            conflicts += res.conflicts.length;
          } on AppError catch (e) {
            _mapFieldErrors(e, chunk);
            rethrow;
          }
        }
      } else {
        for (final r in dirty) {
          try {
            final g = await _repo.grade(r.responseId, score: _parsed(r).value, rev: r.gradeRev);
            if (!mounted) return;
            setState(() {
              _applyResult(g);
              _studentTotal = g.totalScore;
            });
            saved++;
          } on AppError catch (e) {
            if (e.code != 'common.errConflict') {
              _mapFieldErrors(e, [r], single: true);
              rethrow;
            }
            conflicts++;
          }
        }
      }
      if (!mounted) return;
      if (conflicts > 0) {
        // Someone else graded these meanwhile: show their scores, keep nothing of ours for them.
        await _loadRows();
        if (mounted) setState(() => _notice = l10n.gradingConflict(conflicts));
      } else {
        setState(() => _notice = l10n.gradingSaved(saved));
      }
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) {
        setState(() => _saving = false);
        _recount();
        final refused = _shown.where((r) => _serverErrors.containsKey(r.responseId)).firstOrNull?.responseId;
        if (refused ?? typing case final id?) unawaited(_goTo(id));
      }
      if (_refetchAfterSave) {
        _refetchAfterSave = false;
        _reader.hint();
      }
    }
  }

  void _mapFieldErrors(AppError e, List<GradeEntry> sent, {bool single = false}) {
    if (e.fields.isEmpty || !mounted) return;
    setState(() {
      for (final f in e.fields.entries) {
        if (single && f.key == 'score') _serverErrors[sent.first.responseId] = f.value;
        final m = RegExp(r'^grades\.(\d+)\.').firstMatch(f.key);
        final i = m == null ? null : int.tryParse(m.group(1)!);
        if (i != null && i < sent.length) _serverErrors[sent[i].responseId] = f.value;
      }
    });
  }

  Widget _answer(BuildContext context, GradeEntry r, ActivityItem? item) {
    final l10n = AppLocalizations.of(context);
    final a = r.answer;
    if (a.isImage) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MediaImage(key: ValueKey('grade-image-${r.responseId}'), fileId: a.fileId!, url: a.fileUrl, expired: a.fileExpired, height: 120),
          if (a.note != null && a.note!.isNotEmpty) Text(a.note!),
        ],
      );
    }
    if (a.text != null) return USelectableText(a.text!, key: ValueKey('grade-text-${r.responseId}'));
    return Text(answerSummaryOrEmpty(l10n, a, item));
  }

  Widget _row(BuildContext context, GradeEntry r, {required bool byItem, bool last = false}) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final item = _itemOf(r.itemId);
    final index = _activity!.items.indexWhere((i) => i.id == r.itemId);
    final title = byItem
        ? (r.displayName ?? '–')
        : [l10n.actItemNo(index + 1), if (item != null) actTypeLabel(l10n, item.type)].join(' · ');
    final manual = item?.isManual ?? false;
    final card = UObjectCard(
      key: ValueKey('grade-row-${r.responseId}'),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                manual ? (r.graded ? AppIcons.circleCheck : AppIcons.circleDashed) : AppIcons.checkCheck,
                size: 18,
                color: r.graded ? context.appColors.success : theme.colorScheme.outline,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: AiMarked(
                  courseId: widget.courseId,
                  target: 'grade',
                  id: r.responseId,
                  child: Text(title, style: theme.textTheme.titleSmall),
                ),
              ),
              if (!manual) Text(l10n.gradingAuto(examScoreOf(l10n, r.score, item?.points)), key: ValueKey('grade-auto-${r.responseId}')),
              // T-EXAM-07: on a text / image item, whether the score came from the key or from a teacher.
              if (manual && r.graded)
                UChip(
                  key: ValueKey('grade-source-${r.responseId}'),
                  icon: r.manual ? AppIcons.user : AppIcons.clipboardCheck,
                  label: r.manual ? l10n.gradingSourceManual : l10n.gradingSourceAuto,
                ),
            ],
          ),
          if (!byItem && item != null) ...[
            const SizedBox(height: 4),
            MathText(item.prompt, maxLines: 3, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyMedium),
          ],
          const SizedBox(height: 8),
          _answer(context, r, item),
          if (manual && item != null) ...[
            const SizedBox(height: 8),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: ScoreField(
                id: r.responseId,
                who: title,
                controller: _scores[r.responseId]!,
                points: item.points,
                enabled: !_saving,
                last: last,
                serverError: _serverErrors[r.responseId],
                onChanged: () => _scoreChanged(r.responseId),
              ),
            ),
          ],
          if (_theirs[r.responseId] case final theirs?)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Semantics(
                liveRegion: true,
                child: Row(
                  key: ValueKey('grade-theirs-${r.responseId}'),
                  children: [
                    Expanded(child: Text(l10n.gradingTheirs(theirs.score == null ? l10n.gradingTheirsCleared : formatScore(theirs.score)))),
                    UButton.quiet(
                      key: ValueKey('grade-theirs-use-${r.responseId}'),
                      compact: true,
                      onPressed: _saving ? null : () => _useTheirs(r),
                      label: Text(l10n.gradingTheirsUse),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
    if (!manual) return card;
    return ScoreRow(id: r.responseId, controller: _scores[r.responseId]!, rows: _built, tabSteps: !_inGroups, onStep: _step, child: card);
  }

  /// T-EXAM-07: set / change / remove a text item's key after the exam; the run's automatic scores are
  /// recomputed by the server, hand grades stay.
  Future<void> _editKey(ActivityItem item) async {
    if (!await _canLeave() || !mounted) return;
    final l10n = AppLocalizations.of(context);
    final value = await showUDialog<String>(
      context: context,
      builder: (context) => _TextKeyDialog(initial: item.textKeyAnswers.join('\n')),
    );
    if (value == null || !mounted) return;
    setState(() {
      _saving = true;
      _error = null;
      _notice = null;
    });
    try {
      final lines = textKeyLines(value);
      final res = await _repo.setTextKey(_aid, item.id!, correctText: lines.isEmpty ? null : lines.join('\n'), rev: _activity!.rev);
      if (!mounted) return;
      await _load();
      if (mounted) setState(() => _notice = l10n.examKeySaved(res.regraded, res.keptManual));
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _keyPanel(BuildContext context, ActivityItem item) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              item.isKeyedText ? l10n.examKeyShown(item.textKeyAnswers.join(' / ')) : l10n.examKeyNone,
              key: const ValueKey('grading-key'),
              style: theme.textTheme.bodyMedium,
            ),
          ),
          UButton.quiet(
            key: const ValueKey('grading-edit-key'),
            onPressed: _saving ? null : () => _editKey(item),
            icon: AppIcons.pencil,
            label: Text(l10n.examKeyEdit),
          ),
        ],
      ),
    );
  }

  Widget _byItem(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final items = _manualItems;
    final graded = _rows.where((r) => r.graded).length;
    final item = _itemId == null ? null : _itemOf(_itemId!);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        USelect<String?>(
          key: const ValueKey('grading-item'),
          value: _itemId,
          label: l10n.gradingPickItem,
          options: [
            for (final i in items) USelectOption<String?>(i.id, '${l10n.actItemNo(_activity!.items.indexOf(i) + 1)} · ${i.prompt}'),
          ],
          onChanged: _saving ? null : (v) => _switch(() => _itemId = v),
        ),
        if (item != null) ...[
          const SizedBox(height: 24),
          MathText(item.prompt, style: theme.textTheme.titleMedium),
          if (item.mediaFileId != null)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: MediaImage(fileId: item.mediaFileId!, height: 120),
            ),
          if (item.type == 'text' && !item.requireImage) _keyPanel(context, item),
        ],
        const SizedBox(height: 16),
        Text(l10n.gradingProgress(graded, _rows.length), key: const ValueKey('grading-progress')),
        const SizedBox(height: 4),
        UProgressBar(value: _rows.isEmpty ? 0 : graded / _rows.length, height: 6),
        if (_canGroup(item) && _rows.length > 1)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: UChip(
              key: const ValueKey('grading-grouped'),
              label: l10n.clusterGradeToggle,
              selected: _grouped,
              onSelected: _saving ? null : (v) => setState(() => _grouped = v),
            ),
          ),
      ],
    );
  }

  /// Only written answers can be grouped by their wording.
  bool _canGroup(ActivityItem? item) => item != null && item.type == 'text' && !item.requireImage;

  Widget _byStudent(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final students = _handedIn;
    final i = students.indexWhere((s) => s.userId == _userId);
    final current = i < 0 ? null : students[i];
    final total = _studentTotal ?? current?.totalScore;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            UIconButton(
              key: const ValueKey('grading-prev'),
              tooltip: l10n.gradingPrev,
              onPressed: _saving || i <= 0 ? null : () => _switch(() => _userId = students[i - 1].userId),
              icon: AppIcons.chevronLeft,
            ),
            Expanded(
              child: USelect<String>(
                key: ValueKey('grading-student-$_userId'),
                value: current?.userId,
                label: l10n.gradingPickStudent,
                options: [
                  for (final s in students)
                    USelectOption(s.userId, [if (s.seatNo != null) l10n.drawSeat(s.seatNo!), s.displayName].join(' · ')),
                ],
                onChanged: _saving ? null : (v) => _switch(() => _userId = v),
              ),
            ),
            UIconButton(
              key: const ValueKey('grading-next'),
              tooltip: l10n.gradingNext,
              onPressed: _saving || i < 0 || i >= students.length - 1 ? null : () => _switch(() => _userId = students[i + 1].userId),
              icon: AppIcons.chevronRight,
            ),
          ],
        ),
        if (current != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              [
                examSubmissionStatusLabel(l10n, current.status),
                l10n.examTotalScoreValue(examScoreOf(l10n, total, _activity?.totalPoints)),
              ].join(' · '),
              key: const ValueKey('grading-student-total'),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final a = _activity;
    // A bulk grade, a key change or a correction by someone else: read the rows again (throttled), keep what is being typed.
    listenChangedScope(ref, widget.courseId, 'exam_grading', _reader, onlyId: _aid);
    listenReconnect(ref, widget.courseId, _reader);
    Widget body;
    if (a == null) {
      body = _loadError == null ? const ULoading() : ErrorView(error: _loadError!, describe: ErrorCodeMapper.describe, onRetry: _load);
    } else if (a.status != 'closed') {
      body = EmptyView(
        key: const ValueKey('grading-not-settled'),
        icon: AppIcons.hourglass,
        message: a.isLive ? l10n.gradingNotSettled : l10n.err_live_errNotClosed,
      );
    } else if (_manualItems.isEmpty && _mode == 'item') {
      body = EmptyView(
        key: const ValueKey('grading-empty'),
        icon: AppIcons.circleCheckBig,
        kind: EmptyKind.ended,
        message: l10n.gradingNothing,
      );
    } else {
      final byItem = _mode == 'item';
      final rows = _shown;
      final last = _inGroups ? null : _order.lastOrNull;
      final listed = !_loadingRows && _rowsError == null && rows.isNotEmpty;
      body = SafeArea(
        top: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: PageColumn.wide),
                  child: CustomScrollView(
                    key: const ValueKey('grading-list'),
                    slivers: [
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                        sliver: SliverList.list(
                          children: [
                            USegmented<String>(
                              key: const ValueKey('grading-mode'),
                              expand: true,
                              segments: [
                                USegment(value: 'item', icon: AppIcons.list, label: l10n.gradingByItem),
                                USegment(value: 'student', icon: AppIcons.user, label: l10n.gradingByStudent),
                              ],
                              selected: _mode,
                              onChanged: _saving ? null : (v) => _switch(() => _mode = v),
                            ),
                            const SizedBox(height: 16),
                            if (byItem) _byItem(context) else _byStudent(context),
                            const SizedBox(height: 24),
                            if (_loadingRows)
                              const Padding(
                                padding: EdgeInsets.all(24),
                                child: Center(child: USpinner()),
                              )
                            else if (_rowsError != null)
                              ErrorView(error: _rowsError!, describe: ErrorCodeMapper.describe, onRetry: _loadRows)
                            else if (rows.isEmpty)
                              Padding(
                                padding: const EdgeInsets.all(24),
                                child: Center(child: Text(l10n.gradingNoAnswers, key: const ValueKey('grading-no-answers'))),
                              )
                            else if (_inGroups)
                              ClusterGrading(
                                key: ValueKey('cluster-grading-$_itemId'),
                                boardKey: '$_aid/$_itemId/grading',
                                rows: rows,
                                points: _itemOf(_itemId!)!.points,
                                scores: _scores,
                                typed: _typed,
                                enabled: !_saving,
                                row: (r) => _row(context, r, byItem: true),
                                onDraft: () {
                                  setState(_serverErrors.clear);
                                  _recount();
                                },
                              ),
                          ],
                        ),
                      ),
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                        sliver: SliverList.builder(
                          key: _list,
                          itemCount: listed && !_inGroups ? rows.length : 0,
                          itemBuilder: (context, i) => _row(context, rows[i], byItem: byItem, last: rows[i].responseId == last),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const RuleDivider(height: 1),
            Center(
              heightFactor: 1,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: PageColumn.wide),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_notice != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(_notice!, key: const ValueKey('grading-notice')),
                        ),
                      if (_liveNote != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Semantics(liveRegion: true, child: Text(_liveNote!, key: const ValueKey('grading-live-note'))),
                        ),
                      ErrorBanner(error: _error),
                      Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: Focus(
                          focusNode: _saveFocus,
                          child: ValueListenableBuilder<int>(
                            valueListenable: _unsaved,
                            builder: (context, unsaved, _) => SubmitButton(
                              key: const ValueKey('grading-save'),
                              label: unsaved == 0 ? l10n.save : l10n.gradingSaveN(unsaved),
                              busy: _saving,
                              onPressed: unsaved == 0 ? null : _save,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }
    return ValueListenableBuilder<int>(
      valueListenable: _unsaved,
      builder: (context, unsaved, child) => PopScope(
        canPop: unsaved == 0,
        onPopInvokedWithResult: (didPop, _) async {
          if (didPop) return;
          if (await _canLeave() && context.mounted) Navigator.of(context).pop();
        },
        child: child!,
      ),
      child: SaveShortcut(
        // Does nothing while saving or without unsaved scores, like the button.
        onSave: () => unawaited(_save(fromKeys: true)),
        child: BrowserLeaveGuard(
          isDirty: () => _dirtyRows.isNotEmpty,
          confirm: _canLeave,
          child: UPage(
            strip: ActivityPageNav(beforeLeave: _canLeave),
            title: Text(a == null ? l10n.gradingTitle : '${l10n.gradingTitle} · ${a.title}'),
            body: body,
          ),
        ),
      ),
    );
  }
}

/// T-EXAM-07: edits a text key (one accepted answer per line); pops the text, or null when cancelled.
class _TextKeyDialog extends StatefulWidget {
  const _TextKeyDialog({required this.initial});
  final String initial;

  @override
  State<_TextKeyDialog> createState() => _TextKeyDialogState();
}

class _TextKeyDialogState extends State<_TextKeyDialog> {
  late final _text = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return UDialog(
      title: Text(l10n.examKeyEdit),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          UTextField(
            key: const ValueKey('grading-key-field'),
            controller: _text,
            minLines: 2,
            maxLines: 6,
            boxed: true,
            label: l10n.examKeyLabel,
            helper: l10n.examKeyHint,
          ),
          const SizedBox(height: 8),
          Text(l10n.examKeyRegradeNote),
        ],
      ),
      actions: [
        UButton.quiet(onPressed: () => Navigator.of(context).pop(), label: Text(l10n.cancel)),
        UButton(key: const ValueKey('grading-key-save'), onPressed: () => Navigator.of(context).pop(_text.text), label: Text(l10n.save)),
      ],
    );
  }
}

/// Summary of a choice / text answer for the grading list.
String answerSummaryOrEmpty(AppLocalizations l10n, Answer a, ActivityItem? item) {
  if (a.text != null) return a.text!;
  if (a.number case final n?) return numberSummary(n, a.vars);
  // P1-5: where on the picture.
  if (a.point case final p?) return '(${(p.x * 100).round()}%, ${(p.y * 100).round()}%)';
  // T-QST-13: "Other" with the student's own words (scores 0).
  if (a.other != null) return l10n.liveOtherWithText(a.other!);
  if (item == null) return a.options.join(', ');
  final letters = <String>[
    for (var i = 0; i < item.options.length; i++)
      if (a.options.contains(item.options[i].id)) optionLetter(i),
  ];
  return letters.isEmpty ? l10n.gradingNoAnswer : letters.join(', ');
}
