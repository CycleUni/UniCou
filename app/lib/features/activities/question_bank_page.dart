import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/layout/list_detail.dart';
import '../../core/platform/file_saver.dart';
import '../../core/realtime/course_changed.dart';
import '../../core/realtime/live_announce.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/paging/paged.dart';
import '../../shared/paper/paper.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../../shared/widgets/empty_view.dart';
import '../../shared/widgets/error_view.dart';
import '../courses/course_settings_extras.dart' show activitiesCopiedProvider;
import '../courses/courses_repository.dart';
import '../exam/exam_actions.dart';
import '../live/activity_actions.dart';
import 'activities_repository.dart';
import 'activity_editor.dart';
import 'activity_labels.dart';
import 'activity_models.dart';
import 'question_import.dart';
import 'schedule_dialog.dart';

/// Marker for "new question" in the selection.
const _newId = 'new';

/// T-QST-01～06 staff question bank: folder filter, list, and the editor beside it from `expanded` up
/// (SDD §16.5); on smaller windows a row opens its own page.
class QuestionBankPage extends ConsumerStatefulWidget {
  const QuestionBankPage({super.key, required this.courseId});
  final String courseId;

  @override
  ConsumerState<QuestionBankPage> createState() => _QuestionBankPageState();
}

class _QuestionBankPageState extends ConsumerState<QuestionBankPage> {
  String? _folder;
  String? _selected;

  /// The open editor has edits that are not saved.
  bool _editorDirty = false;
  late final PagedController<Activity> _list = PagedController(_fetch);

  PageFetcher<Activity> get _fetch =>
      (cursor) => ref.read(activitiesRepositoryProvider).list(widget.courseId, folder: _folder, cursor: cursor);

  @override
  void initState() {
    super.initState();
    _list.loadMore();
  }

  @override
  void dispose() {
    _list.dispose();
    super.dispose();
  }

  Future<void> _open(String id) async {
    if (ListDetail.isSideBySide(context)) {
      if (id == _selected) return;
      // Picking another question (or a new one) would drop the edits: ask first.
      if (_editorDirty) {
        final l10n = AppLocalizations.of(context);
        final ok = await confirm(
          context,
          title: l10n.actUnsavedTitle,
          message: l10n.actUnsavedMessage,
          confirmLabel: l10n.actDiscard,
          destructive: true,
        );
        if (!ok || !mounted) return;
      }
      setState(() {
        _selected = id;
        _editorDirty = false;
      });
      return;
    }
    await context.push('/courses/${widget.courseId}/activities/$id');
    if (mounted) await _list.reload();
  }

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
    ref.listen(activitiesCopiedProvider, (_, _) => _list.reload());
    // Another teacher added, edited or deleted a question or a folder (docs/02-SDD.md 9.4.6): the list and the folders are read once.
    listenCourseChanged(ref, widget.courseId, 'activities', () {
      ref.invalidate(foldersProvider(widget.courseId));
      _list.reload();
      announceListUpdated(context);
    }, active: () => mounted);
    final folders = ref.watch(foldersProvider(widget.courseId)).value ?? const [];
    final archived = ref.watch(courseArchivedProvider(widget.courseId));
    final list = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Row(
            children: [
              Expanded(
                child: USelect<String?>(
                  key: const ValueKey('folder-filter'),
                  dense: true,
                  value: folders.any((f) => f.id == _folder) ? _folder : null,
                  options: [USelectOption(null, l10n.actAllFolders), for (final f in folders) USelectOption(f.id, f.name)],
                  onChanged: (v) {
                    setState(() => _folder = v);
                    _list.setFetcher(_fetch);
                  },
                ),
              ),
              const SizedBox(width: 12),
              UIconButton(
                key: const ValueKey('export-qti'),
                tooltip: l10n.qexpQti,
                icon: AppIcons.download,
                onPressed: _exporting ? null : _exportQti,
              ),
              if (!archived) ...[
                const SizedBox(width: 4),
                // T-QST-14: import questions from an .xlsx / .csv file.
                UIconButton(
                  key: const ValueKey('import-questions'),
                  tooltip: l10n.qimpTitle,
                  icon: AppIcons.fileUp,
                  onPressed: () async {
                    await context.push<bool>('/courses/${widget.courseId}/activities/import');
                    // Reload however the wizard was left (its back button, a system back or swipe after importing).
                    if (mounted) {
                      ref.invalidate(foldersProvider(widget.courseId));
                      await _list.reload();
                    }
                  },
                ),
                const SizedBox(width: 4),
                UButton(key: const ValueKey('new-activity'), onPressed: () => _open(_newId), icon: AppIcons.plus, label: Text(l10n.actNew)),
              ],
            ],
          ),
        ),
        Expanded(
          child: PagedListView<Activity>(
            controller: _list,
            padding: EdgeInsets.zero,
            empty: EmptyView(key: const ValueKey('activities-empty'), icon: AppIcons.fileQuestionMark, message: l10n.actEmpty),
            itemBuilder: (context, a) => URow(
              key: ValueKey('activity-${a.id}'),
              selected: a.id == _selected,
              leading: Icon(actIcon(a)),
              title: Text(a.title, maxLines: 2, overflow: TextOverflow.ellipsis),
              subtitle: Text(
                [
                  actKindLabel(l10n, a),
                  actStatusLabel(l10n, a.status),
                  if (a.isScheduled && a.scheduledOpenAt != null) taipeiText(a.scheduledOpenAt!),
                  if (a.anonymous) l10n.actAnonymousShort,
                ].join(' · '),
              ),
              trailing: a.responseCount == null ? null : Text(l10n.actResponseCount(a.responseCount!)),
              onTap: () => _open(a.id),
            ),
          ),
        ),
      ],
    );
    final sel = _selected;
    return ListDetail(
      list: list,
      placeholder: EmptyView(icon: AppIcons.notebookPen, message: l10n.actPickOne),
      detail: sel == null
          ? null
          : ActivityDetailPanel(
              key: ValueKey('detail-$sel'),
              courseId: widget.courseId,
              activityId: sel == _newId ? null : sel,
              onSaved: _onSaved,
              onDirtyChanged: (d) => _editorDirty = d,
              onCancel: () => setState(() {
                _selected = null;
                _editorDirty = false;
              }),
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
    required this.onSaved,
    required this.onDeleted,
    required this.onDuplicated,
    this.onActivity,
    this.onCancel,
    this.onDirtyChanged,
  });

  final String courseId;

  /// null = new question.
  final String? activityId;
  final ValueChanged<Activity> onSaved;
  final VoidCallback onDeleted;
  final ValueChanged<Activity> onDuplicated;

  /// The phone page shows the status next to its "編輯題目" title: it is told the activity whenever its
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
    await ref.read(activitiesRepositoryProvider).open(a.id);
    if (mounted) _console(a.id);
  });

  Future<void> _schedule(Activity a) async {
    final saved = await showScheduleDialog(context, activityId: a.id, initialOpenAt: a.scheduledOpenAt);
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

  Future<void> _reset(Activity a) async {
    final reset = await confirmResetActivity(context, ref, a.id);
    if (reset == null || !mounted) return;
    setState(() => _activity = reset);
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
    if (widget.activityId != null && _activity == null) {
      return _loadError == null ? const ULoading() : ErrorView(error: _loadError!, describe: ErrorCodeMapper.describe, onRetry: _fetch);
    }
    final a = _activity;
    final report = widget.onActivity;
    if (report != null && a != null && a.status != _reportedStatus) {
      _reportedStatus = a.status;
      WidgetsBinding.instance.addPostFrameCallback((_) => report(a));
    }
    return Column(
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
                if (a.status == 'ready')
                  UButton.secondary(
                    key: const ValueKey('act-schedule'),
                    onPressed: _busy ? null : () => _schedule(a),
                    icon: AppIcons.calendarClock,
                    label: Text(l10n.actSchedule),
                  ),
                if (a.isScheduled) ...[
                  if (a.scheduledOpenAt != null)
                    Text(l10n.actScheduledAt(taipeiText(a.scheduledOpenAt!)), key: const ValueKey('act-scheduled-at')),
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
        Expanded(
          child: ActivityEditor(
            key: ValueKey('editor-${a?.id ?? 'new'}-${a?.runNo}'),
            courseId: widget.courseId,
            activity: a,
            onCancel: widget.onCancel,
            onDirtyChanged: widget.onDirtyChanged,
            onSaved: (saved) {
              setState(() => _activity = saved);
              widget.onSaved(saved);
            },
          ),
        ),
      ],
    );
  }
}

/// Compact-window page for one question (`/courses/{cid}/activities/{aid|new}`).
class ActivityEditorPage extends StatefulWidget {
  const ActivityEditorPage({super.key, required this.courseId, this.activityId});
  final String courseId;
  final String? activityId;

  @override
  State<ActivityEditorPage> createState() => _ActivityEditorPageState();
}

class _ActivityEditorPageState extends State<ActivityEditorPage> {
  Activity? _activity;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final a = _activity;
    return UPage(
      title: a == null ? Text(widget.activityId == null ? l10n.actNew : l10n.actEdit) : ActivityTitle(activity: a),
      body: _EditorPageBody(courseId: widget.courseId, activityId: widget.activityId, onActivity: (a) => setState(() => _activity = a)),
    );
  }
}

/// "編輯題目" with the activity's status (已結束, 作答中…) right beside it.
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
  const _EditorPageBody({required this.courseId, this.activityId, required this.onActivity});
  final String courseId;
  final String? activityId;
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
