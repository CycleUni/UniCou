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
import '../../shared/paging/paged.dart';
import '../../shared/paging/paged.dart' as paged show Page;
import '../../shared/paper/paper.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../../shared/widgets/empty_view.dart';
import '../../shared/widgets/error_view.dart';
import '../ai_changes/ai_changes_repository.dart' show listenAiUndone;
import '../ai_changes/ai_mark.dart';
import '../courses/course_settings_extras.dart' show activitiesCopiedProvider;
import '../courses/courses_repository.dart';
import '../exam/exam_actions.dart';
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

  /// D15: kind filter (`question` / `set` / `exam` / `peer` / `quick`); null = all. Sent to the server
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
      ref.read(activitiesRepositoryProvider).list(widget.courseId, folder: _folder, kind: _kind, cursor: cursor);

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

  bool _matches(Activity a) {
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
    final known = _list.items.any((x) => x.id == a.id);
    if (known) {
      _list.replaceWhere((x) => x.id == a.id, a);
    } else {
      _list.reload();
    }
    if (_selected == _newId) setState(() => _selected = a.id);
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
    final filtering = _search.text.trim().isNotEmpty || _kind != null || _folder != null;
    // Toolbar controls, built once and arranged by the available width below. The master column is at most
    // 360 wide, so a single row of folder select + three icon buttons + the new-question button left the
    // select only its chevron; narrow columns stack instead (see the LayoutBuilder).
    final folderSelect = USelect<String?>(
      key: const ValueKey('folder-filter'),
      dense: true,
      value: folders.any((f) => f.id == _folder) ? _folder : null,
      options: [USelectOption(null, l10n.actAllFolders), for (final f in folders) USelectOption(f.id, f.name)],
      onChanged: (v) {
        setState(() => _folder = v);
        _list.setFetcher(_fetch);
      },
    );
    final exportButton = UIconButton(
      key: const ValueKey('export-qti'),
      tooltip: l10n.qexpQti,
      icon: AppIcons.download,
      onPressed: _exporting ? null : _exportQti,
    );
    // D15: new chapter folder from the bank itself.
    final addFolderButton = UIconButton(
      key: const ValueKey('bank-add-folder'),
      tooltip: l10n.folderAdd,
      icon: AppIcons.folderPlus,
      onPressed: _creatingFolder ? null : () => _createFolder(folders.length),
    );
    // T-QST-14: import questions from an .xlsx / .csv file.
    final importButton = UIconButton(
      key: const ValueKey('import-questions'),
      tooltip: l10n.qimpTitle,
      icon: AppIcons.fileUp,
      onPressed: () async {
        final away = _leaving();
        await context.push<bool>('/courses/${widget.courseId}/activities/import');
        // Reload however the wizard was left (its back button, a system back or swipe after importing).
        if (mounted && away.mayHaveChanged) {
          ref.invalidate(foldersProvider(widget.courseId));
          await _list.reload();
        }
      },
    );
    final newExamButton = UButton.secondary(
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
    final newButtons = Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.end, children: [newExamButton, newButton]);
    // D15: keyword search and kind filter, so an exam can be found without scrolling the whole bank.
    final searchField = KeyedSubtree(
      key: _searchKey,
      child: UTextField(
        key: const ValueKey('bank-search'),
        controller: _search,
        dense: true,
        prefixIcon: AppIcons.search,
        hint: l10n.pickSearch,
        onChanged: _onSearch,
      ),
    );
    final kindSelect = USelect<String?>(
      key: const ValueKey('kind-filter'),
      dense: true,
      value: _kind,
      options: [
        USelectOption(null, l10n.actKindAll),
        USelectOption('question', l10n.actKindQuestion),
        USelectOption('set', l10n.actKindSet),
        USelectOption('exam', l10n.examKind),
        USelectOption('peer', l10n.actKindPeer),
        USelectOption('quick', l10n.actQuickShort),
      ],
      onChanged: (v) {
        setState(() => _kind = v);
        _list.setFetcher(_fetch);
        if (_search.text.trim().isNotEmpty) _list.loadAll();
      },
    );
    final toolbar = LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
        final actions = Wrap(
          spacing: 4,
          runSpacing: 4,
          children: [exportButton, if (!archived) addFolderButton, if (!archived) importButton],
        );
        // Large text (or a very narrow column): every field takes its own full-width row, so no label is
        // squeezed; the icon actions and the new-question button share a wrapping row under them.
        if (textScale > 1.6 || width < 300) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                folderSelect,
                const SizedBox(height: 8),
                searchField,
                const SizedBox(height: 8),
                kindSelect,
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [actions, if (!archived) newExamButton, if (!archived) newButton],
                ),
              ],
            ),
          );
        }
        // Narrow column (the master pane, phones): the folder select keeps the width the icon buttons
        // leave it, search and kind split the next row evenly, and the new-question button gets its own
        // row instead of crushing the select to its chevron.
        if (width < 560 || textScale > 1.3) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(child: folderSelect),
                    const SizedBox(width: 8),
                    actions,
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(child: searchField),
                    const SizedBox(width: 12),
                    Expanded(child: kindSelect),
                  ],
                ),
                if (!archived) ...[const SizedBox(height: 8), Align(alignment: Alignment.centerRight, child: newButtons)],
              ],
            ),
          );
        }
        // Wide single column: everything fits on the original two rows.
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Row(
                children: [
                  Expanded(child: folderSelect),
                  const SizedBox(width: 12),
                  actions,
                  if (!archived) ...[const SizedBox(width: 4), newButtons],
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Row(
                children: [
                  Expanded(flex: 3, child: searchField),
                  const SizedBox(width: 12),
                  Expanded(flex: 2, child: kindSelect),
                ],
              ),
            ),
          ],
        );
      },
    );
    // The toolbar scrolls where a short window (large text, the AI notice above) has no room for all of it.
    final list = UHeadBody(
      head: toolbar,
      body: PagedListView<Activity>(
        controller: _list,
        ruled: true,
        // Ruled rows inside the 16 px page margin.
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 88),
        filter: _search.text.trim().isEmpty ? null : _matches,
        empty: EmptyView(
          key: const ValueKey('activities-empty'),
          icon: filtering ? AppIcons.searchX : AppIcons.fileQuestionMark,
          kind: filtering ? EmptyKind.notFound : EmptyKind.empty,
          message: filtering ? l10n.actSearchEmpty : l10n.actEmpty,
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
                    UButton(
                      key: const ValueKey('activities-empty-new'),
                      onPressed: () => _open(_newId),
                      icon: AppIcons.plus,
                      label: Text(l10n.actNew),
                    ),
                    UButton.secondary(
                      key: const ValueKey('activities-empty-new-exam'),
                      onPressed: () => _open(_newExamId),
                      icon: AppIcons.fileCheck,
                      label: Text(l10n.actNewExam),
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
                // Narrower than the list pane allows the end of a row, so the title keeps room: the label wraps.
                : ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 160),
                    child: UButton.secondary(key: ValueKey('try-exam-${a.id}'), onPressed: tryOut, label: Text(l10n.examTryAsStudent)),
                  ),
            onTap: pending || failed ? null : () => _open(a.id),
          );
        },
      ),
    );
    final sel = _selected;
    return ListDetail(
      list: list,
      placeholder: EmptyView(icon: AppIcons.notebookPen, message: l10n.actPickOne),
      onCloseDetail: () async {
        if (await _mayLeaveEditor()) _closeEditor();
      },
      detailHoldsBack: () => _editorDirty,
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
    await _run(() async {
      await ref.read(activitiesRepositoryProvider).delete(a.id);
      widget.onDeleted();
    });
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
    return UHeadBody(
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (a != null && report == null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              child: ActivityTitle(activity: a, style: Theme.of(context).textTheme.titleLarge),
            ),
          if (a != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (a.isLive)
                    UButton(
                      key: const ValueKey('act-console'),
                      onPressed: () => _console(a.id),
                      icon: AppIcons.zap,
                      label: Text(l10n.actOpenConsole),
                    )
                  else
                    UButton(
                      key: const ValueKey('act-play'),
                      onPressed: _busy || !a.playable ? null : () => _play(a),
                      icon: AppIcons.play,
                      label: Text(a.status == 'closed' ? l10n.actReplay : l10n.actPlay),
                    ),
                  // D9: a draft cannot play; say why and where the way out is (the editor's save below),
                  // instead of a silently disabled play button.
                  if (a.status == 'draft')
                    Text(l10n.actDraftPlayHint, key: const ValueKey('act-draft-play-hint'), style: Theme.of(context).textTheme.bodyMedium),
                  if (a.status == 'ready')
                    UButton.secondary(
                      key: const ValueKey('act-schedule'),
                      onPressed: _busy ? null : () => _schedule(a),
                      icon: AppIcons.calendarClock,
                      label: Text(l10n.actSchedule),
                    ),
                  if (a.isScheduled) ...[
                    if (a.scheduledOpenAt != null)
                      Text(l10n.actScheduledAt(zone.text(l10n, a.scheduledOpenAt!)), key: const ValueKey('act-scheduled-at')),
                    if (examClassEndOf(a) case final end?)
                      Text(l10n.examTeachLatestEnd(zone.shortText(l10n, end)), key: const ValueKey('act-scheduled-end')),
                    UButton.secondary(
                      key: const ValueKey('act-schedule-edit'),
                      onPressed: _busy ? null : () => _schedule(a),
                      icon: AppIcons.calendarCog,
                      label: Text(l10n.actScheduleEdit),
                    ),
                    UButton.secondary(
                      key: const ValueKey('act-unschedule'),
                      onPressed: _busy ? null : () => _unschedule(a),
                      icon: AppIcons.calendarX,
                      label: Text(l10n.actScheduleCancel),
                    ),
                  ],
                  if (a.status == 'closed' || a.runNo > 1) ...[
                    UButton.secondary(
                      key: const ValueKey('act-review'),
                      // M5-F05: peer results live in the peer console (ranking, averages, comments).
                      onPressed: () => a.isPeer
                          ? context.go('/courses/${widget.courseId}/live/${a.id}')
                          : context.push('/courses/${widget.courseId}/activities/${a.id}/review'),
                      icon: AppIcons.trendingUp,
                      label: Text(l10n.liveReview),
                    ),
                    // Export is a first-level button next to the results on every width (the console and the review
                    // page have the same one); it opens the same dialog everywhere.
                    UButton.secondary(
                      key: const ValueKey('act-export'),
                      onPressed: () => showActivityExport(context, courseId: widget.courseId, activityId: a.id),
                      icon: AppIcons.download,
                      label: Text(l10n.liveExport),
                    ),
                  ],
                  if (a.isExam && a.status == 'closed')
                    ...examStaffActions(context, ref, courseId: widget.courseId, activityId: a.id, monitor: a.exam?.monitor ?? false),
                  // T-EXAM-14: individual time is usually set before the exam.
                  if (a.isExam && a.status != 'closed') examWindowsButton(context, courseId: widget.courseId, activityId: a.id),
                  // Copy, clear records and delete in one "more" menu (the same on every width).
                  UMenuButton<VoidCallback>(
                    key: const ValueKey('act-more'),
                    tooltip: l10n.actMore,
                    onSelected: (run) => run(),
                    // No items while busy: the button is disabled.
                    items: _busy
                        ? const []
                        : [
                            UMenuItem(
                              key: const ValueKey('act-duplicate'),
                              value: () => _duplicate(a),
                              icon: AppIcons.copy,
                              label: l10n.actDuplicate,
                            ),
                            if (a.imagesExpireAt != null && !a.imagesExpired)
                              UMenuItem(
                                key: const ValueKey('act-keep-images'),
                                value: () => _keepImages(a),
                                icon: AppIcons.archive,
                                label: l10n.actKeepImages,
                              ),
                            if (a.status == 'closed')
                              UMenuItem(
                                key: const ValueKey('act-reset'),
                                value: () => _reset(a),
                                icon: AppIcons.rotateCcw,
                                destructive: true,
                                label: l10n.liveReset,
                              ),
                            UMenuItem(
                              key: const ValueKey('act-delete'),
                              value: () => _delete(a),
                              // A playing activity cannot be deleted (stop it first).
                              enabled: !a.isLive,
                              destructive: true,
                              icon: AppIcons.trash2,
                              label: l10n.delete,
                            ),
                          ],
                  ),
                ],
              ),
            ),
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
      body: ActivityEditor(
        key: ValueKey('editor-${a?.id ?? 'new-${widget.initialKind}'}-$_form'),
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
      ),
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
