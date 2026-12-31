import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/layout/list_detail.dart';
import '../../core/platform/file_saver.dart';
import '../../core/realtime/away_from_list.dart';
import '../../core/realtime/course_changed.dart';
import '../../core/realtime/live_announce.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/realtime/live_socket.dart' show LiveEnvelope;
import '../../core/realtime/live_state.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/paging/paged.dart' as paged show Page;
import '../../shared/paging/paged.dart';
import '../../shared/paper/paper.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/action_bar.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../../shared/widgets/empty_view.dart';
import '../../shared/widgets/error_view.dart';
import '../ai_changes/ai_changes_repository.dart' show listenAiUndone;
import '../ai_changes/ai_mark.dart';
import '../courses/course_settings_extras.dart' show activitiesCopiedProvider;
import '../courses/courses_repository.dart';
import '../deleted/deleted_repository.dart' show DeletedKind;
import '../deleted/deleted_undo.dart';
import '../exam/exam_actions.dart';
import '../exam/exam_appeals_page.dart';
import '../exam/exam_open.dart';
import '../exam/exam_windows.dart' show examClassEndOf;
import '../exam/try_exam.dart';
import '../live/activity_actions.dart';
import 'activities_repository.dart';
import 'activity_editor.dart';
import 'activity_labels.dart';
import 'activity_models.dart';
import 'question_import.dart';
import 'schedule_dialog.dart';

/// Marker for "new question" in the selection.
const _newId = 'new';
const _newExamId = 'new-exam';

/// T-QST-01–06 staff question bank: folder filter, list, and the editor beside it from `expanded` up
/// (SDD §16.5); on smaller windows a row opens its own page.
class QuestionBankPage extends ConsumerStatefulWidget {
  const QuestionBankPage({super.key, required this.courseId});
  final String courseId;

  @override
  ConsumerState<QuestionBankPage> createState() => _QuestionBankPageState();
}

class _QuestionBankPageState extends ConsumerState<QuestionBankPage> {
  String? _folder;

  /// The exams, or everything else: two things a teacher looks for by name, each with its own button to add one.
  bool _exams = false;

  /// D15: kind filter (`question` / `set` / `peer` / `quick`), beside [_exams]; null = all. Sent to the server
  /// (`kind` on the list endpoint, as the student exam list already does).
  String? _kind;
  final _search = TextEditingController();
  Timer? _searchDebounce;
  bool _creatingFolder = false;
  String? _selected;

  /// The open editor has edits that are not saved.
  bool _editorDirty = false;
  late final PagedController<Activity> _list = PagedController(_fetch);

  /// What the last read of the list covers of the `activities` / `exams` hints.
  late final HintLedger _ledger = HintLedger.of(context, widget.courseId);

  PageFetcher<Activity> get _fetch =>
      (cursor) => cursor == null ? _firstPage() : _page(cursor);

  Future<paged.Page<Activity>> _firstPage() {
    _ranSince = false;
    return _ledger.during(_page);
  }

  Future<paged.Page<Activity>> _page([String? cursor]) =>
      ref.read(activitiesRepositoryProvider).list(widget.courseId, folder: _folder, kind: _exams ? 'exam' : _kind, cursor: cursor);

  /// Nothing says how many answers a running question has by now, so a list with one in it is read again on the way back.
  bool get _anyLive => _list.items.any((a) => a.isLive);

  /// A question was opened, reset or otherwise run since the list was read (by a co-teacher, while an editor covers the list): the
  /// channel tells the run, no hint follows for the bank.
  bool _ranSince = false;
  StreamSubscription<LiveEnvelope>? _runs;

  /// D15: keyword search over the loaded rows (title and tags); the list endpoint has no keyword
  /// parameter, so a search first pulls the remaining pages, as the roster search does.
  void _onSearch(String q) {
    setState(() {});
    _searchDebounce?.cancel();
    if (q.trim().isEmpty) return;
    _searchDebounce = Timer(const Duration(milliseconds: 250), () {
      if (mounted && _search.text.trim().isNotEmpty) unawaited(_list.loadAll());
    });
  }

  void _showExams(bool exams) {
    if (exams == _exams) return;
    setState(() => _exams = exams);
    _list.setFetcher(_fetch);
    if (_search.text.trim().isNotEmpty) _list.loadAll();
  }

  bool _matches(Activity a) {
    // The server lists by one kind or by none.
    if (a.isExam != _exams) return false;
    final q = _search.text.trim().toLowerCase();
    return q.isEmpty || a.title.toLowerCase().contains(q) || a.tags.any((t) => t.toLowerCase().contains(q));
  }

  /// D15: create a chapter folder here, where folders are used, not only in course settings
  /// (the settings panel keeps rename/reorder/delete).
  Future<void> _createFolder(int folderCount) async {
    final name = await showUDialog<String>(context: context, builder: (_) => const _FolderNameDialog());
    if (name == null || name.isEmpty || !mounted) return;
    setState(() => _creatingFolder = true);
    try {
      final folder = await ref.read(coursesRepositoryProvider).createFolder(widget.courseId, name: name, sort: folderCount * 10);
      if (!mounted) return;
      ref.invalidate(foldersProvider(widget.courseId));
      setState(() => _folder = folder.id);
      await _list.setFetcher(_fetch);
    } on Object catch (e) {
      if (mounted) showToast(context, ErrorCodeMapper.describe(context, e));
    } finally {
      if (mounted) setState(() => _creatingFolder = false);
    }
  }

  @override
  void initState() {
    super.initState();
    _runs = ref.read(liveProvider(widget.courseId).notifier).events.listen((e) {
      if (e.type.startsWith('activity.')) _ranSince = true;
    });
    _list.loadMore();
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    unawaited(_runs?.cancel());
    _list.dispose();
    _search.dispose();
    super.dispose();
  }

  /// The Finalization failed row's retry: snapshot first, then the close again (see LiveController), then
  /// re-read the list so the row shows the server's status either way.
  void _retrySettlement(String id) {
    // The row flips back to Finalizing synchronously; settlement and the list re-read finish behind it.
    final settled = ref.read(liveProvider(widget.courseId)).settledRevision;
    unawaited(
      ref.read(liveProvider(widget.courseId).notifier).retrySettlement(id).then((_) {
        // One that settled has moved the revision, which reloads the list already (see build).
        if (mounted && ref.read(liveProvider(widget.courseId)).settledRevision == settled) unawaited(_list.reload());
      }),
    );
  }

  /// The search box moves between the toolbar's arrangements and keeps the focus and the keyboard.
  final _searchKey = GlobalKey();

  /// Asks first when the editor has edits that would be dropped.
  Future<bool> _mayLeaveEditor() async {
    if (!_editorDirty) return true;
    final l10n = AppLocalizations.of(context);
    final ok = await confirm(
      context,
      title: l10n.actUnsavedTitle,
      message: l10n.actUnsavedMessage,
      confirmLabel: l10n.actDiscard,
      destructive: true,
    );
    return ok && mounted;
  }

  void _closeEditor() => setState(() {
    _selected = null;
    _editorDirty = false;
  });

  Future<void> _open(String id) async {
    // A settling / failed row is not opened: its actions wait for the settlement (or the retry).
    if (ref.read(liveProvider(widget.courseId)).settlementFor('activity', id) != null) return;
    if (ListDetail.isSideBySide(context)) {
      if (id == _selected) return;
      // Picking another question (or a new one) would drop the edits: ask first.
      if (!await _mayLeaveEditor()) return;
      setState(() {
        _selected = id;
        _editorDirty = false;
      });
      return;
    }
    final away = _leaving();
    final location = id == _newExamId
        ? '/courses/${widget.courseId}/activities/$_newId?kind=exam'
        : '/courses/${widget.courseId}/activities/$id';
    await context.push(location);
    if (mounted && (_anyLive || _ranSince || away.mayHaveChanged)) await _list.reload();
  }

  /// Exams have a hint of their own (`exams`), which this list otherwise reads on the way back only.
  AwayFromList _leaving() => AwayFromList(ref, widget.courseId, ledger: _ledger, scopes: const ['activities', 'exams']);

  bool _exporting = false;

  /// P1-3: the bank (or the chapter shown) as a QTI package.
  Future<void> _exportQti() async {
    final l10n = AppLocalizations.of(context);
    final save = ref.read(fileSaverProvider);
    setState(() => _exporting = true);
    try {
      final out = await ref.read(questionImportRepositoryProvider).exportQti(widget.courseId, folderId: _folder);
      await save('question-bank-qti.zip', out.bytes, 'application/zip');
      if (mounted) {
        showToast(context, out.skipped > 0 ? l10n.qexpDoneSkipped(out.exported, out.skipped) : l10n.qexpDone(out.exported));
      }
    } on Object catch (e) {
      if (mounted) showToast(context, ErrorCodeMapper.describe(context, e));
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  void _onSaved(Activity a) {
    // The view may have been switched while the new one was being written: show the list it went into.
    if (_selected == _newId || _selected == _newExamId) _showExams(a.isExam);
    final known = _list.items.any((x) => x.id == a.id);
    if (known) {
      _list.replaceWhere((x) => x.id == a.id, a);
    } else {
      _list.reload();
    }
    if (_selected == _newId || _selected == _newExamId) setState(() => _selected = a.id);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    ref.listen(liveProvider(widget.courseId).select((s) => s.settledRevision), (_, _) => _list.reload());
    // Settlement overlay on the REST rows: a stopped question shows Finalizing / Finalization failed in place
    // while the teacher works on other rows, and a just-settled one shows Closed with the settled
    // event's count at once — the settledRevision reload above then corrects the row from REST
    // in the background.
    final settlements = ref.watch(liveProvider(widget.courseId).select((s) => s.settlements));
    final settled = ref.watch(liveProvider(widget.courseId).select((s) => s.settled));
    ref.listen(activitiesCopiedProvider, (_, _) => _list.reload());
    listenAiUndone(ref, widget.courseId, const {'activity', 'folder', 'live'}, () {
      // The open editor may show what is no longer there; one with edits keeps them, and saving says so.
      if (!_editorDirty && _selected != _newId) _closeEditor();
      _list.reload();
    });
    // Another teacher added, edited or deleted a question or a folder (docs/02-SDD.md 9.4.6): the list and the folders are read once.
    listenCourseChanged(
      ref,
      widget.courseId,
      'activities',
      () {
        _list.reload();
        announceListUpdated(context);
      },
      active: () => mounted,
      ledger: _ledger,
    );
    listenCourseChanged(
      ref,
      widget.courseId,
      'activities',
      () => ref.invalidate(foldersProvider(widget.courseId)),
      active: () => mounted,
      ledger: ref.watch(hintLedgerProvider((widget.courseId, 'folders'))),
      readKey: 'folders',
    );
    final folders = ref.watch(foldersProvider(widget.courseId)).value ?? const [];
    final archived = ref.watch(courseArchivedProvider(widget.courseId));
    final zone = ref.watch(courseZoneProvider(widget.courseId));
    // D22: a filtered-to-nothing bank is not an empty bank; the two empty states offer different actions.
    final filtering = _search.text.trim().isNotEmpty || (!_exams && _kind != null) || _folder != null;
    // Toolbar controls, built once and arranged by the available width below (the master column is at most 360 wide).
    final folderSelect = USelect<String?>(
      key: const ValueKey('folder-filter'),
      value: folders.any((f) => f.id == _folder) ? _folder : null,
      options: [USelectOption(null, l10n.actAllFolders), for (final f in folders) USelectOption(f.id, f.name)],
      onChanged: (v) {
        setState(() => _folder = v);
        _list.setFetcher(_fetch);
      },
    );
    Future<void> importFile() async {
      final away = _leaving();
      await context.push<bool>('/courses/${widget.courseId}/activities/import');
      // Reload however the wizard was left (its back button, a system back or swipe after importing).
      if (mounted && away.mayHaveChanged) {
        ref.invalidate(foldersProvider(widget.courseId));
        await _list.reload();
      }
    }

    final more = MoreMenu(
      key: const ValueKey('bank-more'),
      actions: [
        if (!archived) ...[
          // D15: new chapter folder from the bank itself.
          PageAction(
            key: const ValueKey('bank-add-folder'),
            section: l10n.groupManage,
            label: l10n.folderAdd,
            icon: AppIcons.folderPlus,
            onPressed: _creatingFolder ? null : () => _createFolder(folders.length),
          ),
          // T-QST-14: import questions from an .xlsx / .csv file.
          PageAction(
            key: const ValueKey('import-questions'),
            section: l10n.groupFile,
            label: l10n.qimpTitle,
            icon: AppIcons.fileUp,
            onPressed: importFile,
          ),
        ],
        PageAction(
          key: const ValueKey('export-qti'),
          section: l10n.groupFile,
          label: l10n.qexpQti,
          icon: AppIcons.download,
          onPressed: _exporting ? null : _exportQti,
        ),
      ],
    );
    final newExamButton = UButton(
      key: const ValueKey('new-exam'),
      onPressed: () => _open(_newExamId),
      icon: AppIcons.fileCheck,
      label: Text(l10n.actNewExam),
    );
    final newButton = UButton(
      key: const ValueKey('new-activity'),
      onPressed: () => _open(_newId),
      icon: AppIcons.plus,
      label: Text(l10n.actNew),
    );
    // D15: keyword search and kind filter, so an exam can be found without scrolling the whole bank.
    final searchField = KeyedSubtree(
      key: _searchKey,
      child: UTextField(
        key: const ValueKey('bank-search'),
        controller: _search,
        prefixIcon: AppIcons.search,
        hint: l10n.pickSearch,
        onChanged: _onSearch,
      ),
    );
    final kindSelect = USelect<String?>(
      key: const ValueKey('kind-filter'),
      value: _kind,
      options: [
        USelectOption(null, l10n.actKindAll),
        USelectOption('question', l10n.actKindQuestion),
        USelectOption('set', l10n.actKindSet),
        USelectOption('peer', l10n.actKindPeer),
        USelectOption('quick', l10n.actQuickShort),
      ],
      onChanged: (v) {
        setState(() => _kind = v);
        _list.setFetcher(_fetch);
        if (_search.text.trim().isNotEmpty) _list.loadAll();
      },
    );
    final view = USegmented<bool>(
      key: const ValueKey('bank-view'),
      segments: [
        USegment(key: const ValueKey('bank-questions'), value: false, label: l10n.bankQuestions, icon: AppIcons.fileQuestionMark),
        USegment(key: const ValueKey('bank-exams'), value: true, label: l10n.bankExams, icon: AppIcons.fileCheck),
      ],
      selected: _exams,
      onChanged: _showExams,
    );
    final createButton = _exams ? newExamButton : newButton;
    // Looking for a question first (search, then the two filters), then what can be done: the same order as the roster.
    Widget toolbar({required bool create}) => LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
        // Large text (or a very narrow column): every field takes its own full-width row, so no label is squeezed.
        final stacked = textScale > 1.6 || width < 300;
        final wide = width >= 560 && textScale <= 1.3;
        final filters = _exams
            ? folderSelect
            : stacked
            ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [folderSelect, const SizedBox(height: 8), kindSelect])
            : Row(
                children: [
                  Expanded(child: folderSelect),
                  const SizedBox(width: 12),
                  Expanded(child: kindSelect),
                ],
              );
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              view,
              const SizedBox(height: 8),
              // The menu ends the first row, so that the buttons have the whole width below.
              Row(
                children: [
                  Expanded(child: searchField),
                  const SizedBox(width: 12),
                  if (wide && create) ...[createButton, const SizedBox(width: 4)],
                  more,
                ],
              ),
              const SizedBox(height: 8),
              filters,
              if (!wide && create) ...[const SizedBox(height: 8), createButton],
            ],
          ),
        );
      },
    );
    final list = PagedListView<Activity>(
      controller: _list,
      head: toolbar(create: !archived),
      // An empty bank offers them itself; a filter without a match does not.
      emptyHead: filtering ? null : toolbar(create: false),
      ruled: true,
      // Ruled rows inside the 16 px page margin.
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 88),
      filter: _matches,
      empty: EmptyView(
        key: const ValueKey('activities-empty'),
        icon: filtering ? AppIcons.searchX : (_exams ? AppIcons.fileCheck : AppIcons.fileQuestionMark),
        kind: filtering ? EmptyKind.notFound : EmptyKind.empty,
        message: filtering ? l10n.actSearchEmpty : (_exams ? l10n.bankNoExams : l10n.actEmpty),
        // D22: no match offers clearing the filters; a truly empty bank offers creating the first
        // question or chapter folder. An archived course offers neither.
        action: filtering
            ? UButton.secondary(
                key: const ValueKey('activities-clear-filters'),
                onPressed: () {
                  _search.clear();
                  setState(() {
                    _kind = null;
                    _folder = null;
                  });
                  _list.setFetcher(_fetch);
                },
                label: Text(l10n.emptyClearFilters),
              )
            : archived
            ? null
            : Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  if (_exams)
                    UButton(
                      key: const ValueKey('activities-empty-new-exam'),
                      onPressed: () => _open(_newExamId),
                      icon: AppIcons.fileCheck,
                      label: Text(l10n.actNewExam),
                    )
                  else
                    UButton(
                      key: const ValueKey('activities-empty-new'),
                      onPressed: () => _open(_newId),
                      icon: AppIcons.plus,
                      label: Text(l10n.actNew),
                    ),
                  UButton.secondary(
                    key: const ValueKey('activities-empty-folder'),
                    onPressed: _creatingFolder ? null : () => _createFolder(folders.length),
                    icon: AppIcons.folderPlus,
                    label: Text(l10n.folderAdd),
                  ),
                ],
              ),
      ),
      itemBuilder: (context, a) {
        final settlement = settlements[EntitySettlement.settlementKey('activity', a.id)];
        final failed = settlement?.failed == true || a.status == 'flush_failed';
        final pending = !failed && (settlement != null || a.status == 'closing' || a.status == 'flushing');
        final justSettled = settled[a.id];
        final settledCount = (justSettled?.stats?['answered_count'] as num?)?.toInt() ?? justSettled?.answeredCount;
        final count = settledCount ?? a.submissionCount ?? a.responseCount;
        final status = failed
            ? l10n.actStatusSettleFailed
            : pending
            ? l10n.actStatusSettling
            : justSettled != null && a.status != 'closed'
            ? l10n.actStatusClosed
            : actStatusLabel(l10n, a.status);
        final error = settlement?.error;
        final tryOut = failed || pending ? null : ref.watch(tryExamProvider)(a.id);
        return UListRow(
          key: ValueKey('activity-${a.id}'),
          selected: a.id == _selected,
          leading: Icon(actIcon(a)),
          title: AiMarked(
            courseId: widget.courseId,
            target: 'activity',
            id: a.id,
            child: Text(a.title, maxLines: 2, overflow: TextOverflow.ellipsis),
          ),
          subtitle: Text(
            [
              actKindLabel(l10n, a),
              status,
              if (failed && error != null && error is! SettlementTimeout) ErrorCodeMapper.describe(context, error),
              if (a.isScheduled && a.scheduledOpenAt != null) zone.text(l10n, a.scheduledOpenAt!),
              if (a.anonymous) l10n.actAnonymousShort,
            ].join(' · '),
          ),
          // Pending: gray ground + spinner + Finalizing, row disabled. Failed: the retry is
          // the row's one action. Other rows are unaffected either way.
          pendingLabel: pending ? l10n.actStatusSettling : null,
          trailing: failed
              ? UButton.secondary(
                  key: ValueKey('retry-settle-${a.id}'),
                  onPressed: () => _retrySettlement(a.id),
                  icon: AppIcons.refreshCw,
                  label: Text(l10n.retry),
                )
              : count != null
              // Both do not fit the end of a row on a phone or in the list pane: the count wins.
              ? Text(l10n.actResponseCount(count))
              : tryOut == null
              ? null
              : UButton.secondary(key: ValueKey('try-exam-${a.id}'), onPressed: tryOut, label: Text(l10n.examTryAsStudent)),
          onTap: pending || failed ? null : () => _open(a.id),
        );
      },
    );
    final sel = _selected;
    return ListenableBuilder(
      listenable: _list,
      builder: (context, _) => ListDetail(
        list: list,
        placeholder: EmptyView(icon: AppIcons.notebookPen, message: _exams ? l10n.bankPickExam : l10n.actPickOne),
        onCloseDetail: () async {
          if (await _mayLeaveEditor()) _closeEditor();
        },
        detailHoldsBack: () => _editorDirty,
        nothingToPick: !filtering && _list.isEmpty,
        detail: sel == null
            ? null
            : ActivityDetailPanel(
                key: ValueKey('detail-$sel'),
                courseId: widget.courseId,
                activityId: sel == _newId || sel == _newExamId ? null : sel,
                initialKind: sel == _newExamId ? 'exam' : 'question',
                onSaved: _onSaved,
                // The editor goes on to the next new question; the list shows the one just made.
                onSavedNext: (_) => _list.reload(),
                onDirtyChanged: (d) => _editorDirty = d,
                onCancel: _closeEditor,
                onDeleted: () {
                  setState(() => _selected = null);
                  _list.reload();
                },
                onDuplicated: (a) {
                  setState(() => _selected = a.id);
                  _list.reload();
                },
              ),
      ),
    );
  }
}

/// One question: actions (play, console, duplicate, delete) above the editor.
class ActivityDetailPanel extends ConsumerStatefulWidget {
  const ActivityDetailPanel({
    super.key,
    required this.courseId,
    required this.activityId,
    this.initialKind = 'question',
    required this.onSaved,
    this.onSavedNext,
    required this.onDeleted,
    required this.onDuplicated,
    this.onActivity,
    this.onCancel,
    this.onDirtyChanged,
  });

  final String courseId;

  /// null = new question.
  final String? activityId;
  final String initialKind;
  final ValueChanged<Activity> onSaved;

  /// A new question was saved and the editor stayed for another one ([ActivityEditor.onSavedNext]).
  final ValueChanged<Activity>? onSavedNext;
  final VoidCallback onDeleted;
  final ValueChanged<Activity> onDuplicated;

  /// The phone page shows the status next to its "Edit question" title: it is told the activity whenever its
  /// status changes. Without it (list + detail) the panel shows that title row itself.
  final ValueChanged<Activity>? onActivity;

  /// "Cancel" at the left of the editor's bottom bar.
  final VoidCallback? onCancel;

  /// The editor's unsaved-edits flag, for whoever can switch the panel away.
  final ValueChanged<bool>? onDirtyChanged;

  @override
  ConsumerState<ActivityDetailPanel> createState() => _ActivityDetailPanelState();
}

class _ActivityDetailPanelState extends ConsumerState<ActivityDetailPanel> {
  Activity? _activity;
  String? _reportedStatus;
  Object? _loadError;
  Object? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (widget.activityId != null) _fetch();
  }

  Future<void> _fetch() async {
    setState(() => _loadError = null);
    try {
      final a = await ref.read(activitiesRepositoryProvider).get(widget.activityId!);
      if (mounted) setState(() => _activity = a);
    } on Object catch (e) {
      if (mounted) setState(() => _loadError = e);
    }
  }

  /// The form has edits that are not saved.
  bool _dirty = false;

  /// Counts the forms built anew: the question opened or ended meanwhile, or its records were cleared.
  int _form = 0;

  /// The question opened or ended in class while its page was here: the page says so, and offers what fits. A form with
  /// edits stays as it is; the server answers for it on saving.
  Future<void> _onLiveChange(ActivityChange? c) async {
    final a = _activity;
    if (c == null || a == null || c.activityId != a.id) return;
    var next = a.copyWith(status: 'open');
    if (!c.opened) {
      try {
        next = await ref.read(activitiesRepositoryProvider).get(a.id);
      } on Object {
        next = a.copyWith(status: 'closed');
      }
    }
    if (!mounted || _activity?.id != a.id) return;
    setState(() {
      _activity = next;
      if (!_dirty) _form++;
    });
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _console(String id) => context.go('/courses/${widget.courseId}/live/$id');

  Future<void> _play(Activity a) => _run(() async {
    final opened = await openActivityAsking(context, ref, a);
    if (opened != null && mounted) _console(a.id);
  });

  Future<void> _schedule(Activity a) async {
    final saved = await showScheduleDialog(context, activity: a);
    if (saved && mounted) await _refreshAfterSchedule();
  }

  Future<void> _unschedule(Activity a) => _run(() async {
    await ref.read(activitiesRepositoryProvider).unschedule(a.id);
    await _refreshAfterSchedule();
  });

  Future<void> _refreshAfterSchedule() async {
    final fresh = await ref.read(activitiesRepositoryProvider).get(widget.activityId!);
    if (!mounted) return;
    setState(() => _activity = fresh);
    widget.onSaved(fresh);
  }

  Future<void> _duplicate(Activity a) => _run(() async {
    final copy = await ref.read(activitiesRepositoryProvider).duplicate(a.id);
    widget.onDuplicated(copy);
  });

  Future<void> _keepImages(Activity a) => _run(() async {
    final until = await ref.read(activitiesRepositoryProvider).keepImages(a.id);
    if (mounted) setState(() => _activity = _activity?.withImagesKept(until));
  });

  Future<void> _reset(Activity a) async {
    final reset = await confirmResetActivity(context, ref, a.id, courseId: widget.courseId);
    if (reset == null || !mounted) return;
    setState(() {
      _activity = reset;
      _dirty = false;
      _form++;
    });
    widget.onSaved(reset);
  }

  Future<void> _delete(Activity a) async {
    final l10n = AppLocalizations.of(context);
    if (!await confirm(context, title: l10n.actDelete, message: l10n.actDeleteConfirm, confirmLabel: l10n.delete, destructive: true)) {
      return;
    }
    if (!mounted) return;
    final notice = DeletedNotice.of(context);
    await _run(() async {
      await ref.read(activitiesRepositoryProvider).delete(a.id);
      notice.show(widget.courseId, DeletedKind.activity, a.id);
      widget.onDeleted();
    });
  }

  /// One main action by the question's state, the results or the schedule beside it, everything else by kind in "more".
  Widget _actionBar(AppLocalizations l10n, Activity a) {
    final page = '/courses/${widget.courseId}/activities/${a.id}';
    final closed = a.status == 'closed';
    final results = closed || a.runNo > 1;
    final gradable = a.isExam && closed;
    // SDD §22.58.7: a button while one waits for an answer, else an entry of the menu.
    final waiting = gradable ? openAppeals(ref, widget.courseId, a.id) : 0;
    void appeals() => context.push('$page/appeals');
    final play = PageAction(
      key: const ValueKey('act-play'),
      section: l10n.groupAnswering,
      onPressed: _busy || !a.playable ? null : () => _play(a),
      icon: AppIcons.play,
      label: closed ? l10n.actReplay : l10n.actPlay,
    );
    final schedule = [
      if (a.status == 'ready')
        PageAction(
          key: const ValueKey('act-schedule'),
          section: l10n.groupAnswering,
          onPressed: _busy ? null : () => _schedule(a),
          icon: AppIcons.calendarClock,
          label: l10n.actSchedule,
        ),
      if (a.isScheduled)
        PageAction(
          key: const ValueKey('act-schedule-edit'),
          section: l10n.groupAnswering,
          onPressed: _busy ? null : () => _schedule(a),
          icon: AppIcons.calendarCog,
          label: l10n.actScheduleEdit,
        ),
    ];
    // T-EXAM-14: individual time is usually set before the exam.
    final windows = [
      if (a.isExam)
        PageAction(
          key: const ValueKey('exam-windows'),
          section: l10n.groupAnswering,
          onPressed: () => context.push('$page/windows'),
          icon: AppIcons.timer,
          label: l10n.examWindowsTitle,
        ),
    ];
    final beside = results ? const <PageAction>[] : [...schedule, ...windows];
    void export() => showActivityExport(context, courseId: widget.courseId, activityId: a.id);
    return ActionBar(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      primary: a.isLive
          ? UButton(
              key: const ValueKey('act-console'),
              onPressed: () => _console(a.id),
              icon: AppIcons.zap,
              label: Text(l10n.actOpenConsole),
            )
          : gradable
          ? UButton(
              key: const ValueKey('exam-grading'),
              onPressed: () => context.push('$page/grading'),
              icon: AppIcons.messageSquareQuote,
              label: Text(l10n.gradingTitle),
            )
          : UButton(key: play.key, onPressed: play.onPressed, icon: play.icon, label: Text(play.label)),
      secondary: [
        if (waiting > 0) ExamAppealsButton(courseId: widget.courseId, activityId: a.id, onPressed: appeals),
        if (results) ...[
          UButton.secondary(
            key: const ValueKey('act-review'),
            // M5-F05: peer results live in the peer console (ranking, averages, comments).
            onPressed: () => a.isPeer ? context.go('/courses/${widget.courseId}/live/${a.id}') : context.push('$page/review'),
            icon: AppIcons.trendingUp,
            label: Text(l10n.liveReview),
          ),
          // Export is a first-level button next to the results on every width (the console and the review
          // page have the same one); an exam has two kinds of it behind the one button.
          if (gradable)
            UButtonMenu<VoidCallback>(
              key: const ValueKey('act-export-menu'),
              icon: AppIcons.download,
              label: l10n.exportMenu,
              onSelected: (run) => run(),
              items: [
                UMenuItem(key: const ValueKey('act-export'), value: export, icon: AppIcons.list, label: l10n.liveExport),
                UMenuItem(
                  key: const ValueKey('exam-export'),
                  value: () => showExamScoresExport(context, ref, courseId: widget.courseId, activityId: a.id),
                  icon: AppIcons.trophy,
                  label: l10n.examExportScores,
                ),
              ],
            )
          else
            UButton.secondary(key: const ValueKey('act-export'), onPressed: export, icon: AppIcons.download, label: Text(l10n.liveExport)),
        ],
        for (final x in beside) UButton.secondary(key: x.key, onPressed: x.onPressed, icon: x.icon, label: Text(x.label)),
      ],
      more: MoreMenu(
        key: const ValueKey('act-more'),
        // No items while busy: the button is disabled.
        actions: _busy
            ? const []
            : [
                if (gradable) play,
                if (results) ...[...schedule, ...windows],
                if (a.isScheduled)
                  PageAction(
                    key: const ValueKey('act-unschedule'),
                    section: l10n.groupAnswering,
                    onPressed: () => _unschedule(a),
                    icon: AppIcons.calendarX,
                    label: l10n.actScheduleCancel,
                  ),
                if (gradable) ...[
                  // T-EXAM-09: the proctoring log, only when it is on (T-EXAM-11).
                  if (a.exam?.monitor ?? false)
                    PageAction(
                      key: const ValueKey('exam-monitor'),
                      section: l10n.groupAnalysis,
                      onPressed: () => context.push('$page/monitor'),
                      icon: AppIcons.eye,
                      label: l10n.examMonitorTitle,
                    ),
                  PageAction(
                    key: const ValueKey('exam-stats'),
                    section: l10n.groupAnalysis,
                    onPressed: () => context.push('$page/exam-stats'),
                    icon: AppIcons.trophy,
                    label: l10n.examStatsTitle,
                  ),
                  if (waiting == 0)
                    PageAction(
                      key: const ValueKey('exam-appeals'),
                      section: l10n.groupAnalysis,
                      onPressed: appeals,
                      icon: AppIcons.messageSquareQuote,
                      label: l10n.appealsTitle,
                    ),
                ],
                PageAction(
                  key: const ValueKey('act-duplicate'),
                  section: l10n.groupManage,
                  onPressed: () => _duplicate(a),
                  icon: AppIcons.copy,
                  label: l10n.actDuplicate,
                ),
                if (a.imagesExpireAt != null && !a.imagesExpired)
                  PageAction(
                    key: const ValueKey('act-keep-images'),
                    section: l10n.groupManage,
                    onPressed: () => _keepImages(a),
                    icon: AppIcons.archive,
                    label: l10n.actKeepImages,
                  ),
                if (closed)
                  PageAction(
                    key: const ValueKey('act-reset'),
                    destructive: true,
                    onPressed: () => _reset(a),
                    icon: AppIcons.rotateCcw,
                    label: l10n.liveReset,
                  ),
                PageAction(
                  key: const ValueKey('act-delete'),
                  destructive: true,
                  // A playing activity cannot be deleted (stop it first).
                  onPressed: a.isLive ? null : () => _delete(a),
                  icon: AppIcons.trash2,
                  label: l10n.delete,
                ),
              ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final zone = ref.watch(courseZoneProvider(widget.courseId));
    ref.listen(liveProvider(widget.courseId).select((s) => s.lastActivityChange), (_, c) => _onLiveChange(c));
    if (widget.activityId != null && _activity == null) {
      return _loadError == null ? const ULoading() : ErrorView(error: _loadError!, describe: ErrorCodeMapper.describe, onRetry: _fetch);
    }
    final a = _activity;
    final report = widget.onActivity;
    if (report != null && a != null && a.status != _reportedStatus) {
      _reportedStatus = a.status;
      WidgetsBinding.instance.addPostFrameCallback((_) => report(a));
    }
    return ActivityEditor(
      key: ValueKey('editor-${a?.id ?? 'new-${widget.initialKind}'}-$_form'),
      head: PageColumn(
        width: PageWidth.form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (a != null && report == null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                child: ActivityTitle(activity: a, style: Theme.of(context).textTheme.titleLarge),
              ),
            if (a != null) ...[
              _actionBar(l10n, a),
              // D9: a draft cannot play; say why and where the way out is (the editor's save below), instead of a silently
              // disabled play button. A scheduled one says when it opens.
              for (final (key, text) in [
                if (a.status == 'draft') ('act-draft-play-hint', l10n.actDraftPlayHint),
                if (a.isScheduled && a.scheduledOpenAt != null)
                  ('act-scheduled-at', l10n.actScheduledAt(zone.text(l10n, a.scheduledOpenAt!))),
                if (a.isScheduled)
                  if (examClassEndOf(a) case final end?) ('act-scheduled-end', l10n.examTeachLatestEnd(zone.shortText(l10n, end))),
              ])
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: Text(text, key: ValueKey(key), style: Theme.of(context).textTheme.bodyMedium),
                ),
            ],
            if (a?.imagesExpireAt case final at?)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Text(
                  a!.imagesExpired ? l10n.actImagesExpired : l10n.actImagesExpireOn(zone.date(at)),
                  key: const ValueKey('act-images-expiry'),
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: ErrorBanner(error: _error),
              ),
            // M5-F05: playing a peer review needs course groups (`fields.peer`).
            if (ErrorCodeMapper.fieldError(l10n, _error, 'peer') case final e?)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(
                  e,
                  key: const ValueKey('play-peer-error'),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
          ],
        ),
      ),
      courseId: widget.courseId,
      initialKind: widget.initialKind,
      activity: a,
      onCancel: widget.onCancel,
      onDirtyChanged: (dirty) {
        _dirty = dirty;
        widget.onDirtyChanged?.call(dirty);
      },
      onSavedNext: widget.onSavedNext,
      onSaved: (saved) {
        setState(() => _activity = saved);
        widget.onSaved(saved);
      },
    );
  }
}

/// Compact-window page for one question (`/courses/{cid}/activities/{aid|new}`).
class ActivityEditorPage extends StatefulWidget {
  const ActivityEditorPage({super.key, required this.courseId, this.activityId, this.initialKind = 'question'});
  final String courseId;
  final String? activityId;
  final String initialKind;

  @override
  State<ActivityEditorPage> createState() => _ActivityEditorPageState();
}

class _ActivityEditorPageState extends State<ActivityEditorPage> {
  Activity? _activity;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final a = _activity;
    final newTitle = widget.initialKind == 'exam' ? l10n.actNewExam : l10n.actNew;
    return UPage(
      title: a == null
          ? Text(widget.activityId == null ? newTitle : l10n.actEdit)
          : AiMarked(
              courseId: widget.courseId,
              target: 'activity',
              id: a.id,
              child: ActivityTitle(activity: a),
            ),
      body: _EditorPageBody(
        courseId: widget.courseId,
        activityId: widget.activityId,
        initialKind: widget.initialKind,
        onActivity: (a) => setState(() => _activity = a),
      ),
    );
  }
}

/// "Edit question" with the activity's status (Closed, Live…) right beside it.
class ActivityTitle extends StatelessWidget {
  const ActivityTitle({super.key, required this.activity, this.style});
  final Activity activity;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(l10n.actEdit, style: style, overflow: TextOverflow.ellipsis),
        ),
        const SizedBox(width: 12),
        PaperTag(
          actStatusLabel(l10n, activity.status),
          key: const ValueKey('act-status'),
          variant: activity.status == 'open' ? PaperTagVariant.brick : PaperTagVariant.normal,
        ),
      ],
    );
  }
}

class _EditorPageBody extends StatefulWidget {
  const _EditorPageBody({required this.courseId, this.activityId, this.initialKind = 'question', required this.onActivity});
  final String courseId;
  final String? activityId;
  final String initialKind;
  final ValueChanged<Activity> onActivity;

  @override
  State<_EditorPageBody> createState() => _EditorPageBodyState();
}

class _EditorPageBodyState extends State<_EditorPageBody> {
  late String? _id = widget.activityId;

  @override
  Widget build(BuildContext context) => ActivityDetailPanel(
    key: ValueKey('page-detail-$_id'),
    courseId: widget.courseId,
    activityId: _id,
    initialKind: widget.initialKind,
    onActivity: widget.onActivity,
    onCancel: () => Navigator.of(context).maybePop(),
    onSaved: (a) {
      // A new question becomes an existing one: actions appear above the editor.
      if (_id == null) setState(() => _id = a.id);
    },
    onDeleted: () => Navigator.of(context).maybePop(),
    onDuplicated: (a) => context.pushReplacement('/courses/${widget.courseId}/activities/${a.id}'),
  );
}

/// D15: name for a new chapter folder (same shape as the settings panel's dialog; owns its controller so
/// it is disposed only after the dialog's exit animation).
class _FolderNameDialog extends StatefulWidget {
  const _FolderNameDialog();

  @override
  State<_FolderNameDialog> createState() => _FolderNameDialogState();
}

class _FolderNameDialogState extends State<_FolderNameDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return UDialog(
      title: Text(l10n.folderAdd),
      content: UTextField(
        key: const ValueKey('bank-folder-name'),
        controller: _controller,
        autofocus: true,
        maxLength: 50,
        label: l10n.folderName,
        onSubmitted: (v) => Navigator.of(context).pop(v.trim()),
      ),
      actions: [
        UButton.quiet(onPressed: () => Navigator.of(context).pop(), label: Text(l10n.cancel)),
        UButton(
          key: const ValueKey('bank-folder-save'),
          onPressed: () => Navigator.of(context).pop(_controller.text.trim()),
          label: Text(l10n.save),
        ),
      ],
    );
  }
}
