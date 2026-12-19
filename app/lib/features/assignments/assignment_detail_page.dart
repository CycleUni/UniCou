import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/app_error.dart';
import '../../core/realtime/course_changed.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/realtime/live_state.dart' show ContentEvent;
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/paging/paged.dart';
import '../../shared/paper/paper.dart';
import '../../shared/ui/ui.dart';
import '../../shared/uploads/file_download.dart';
import '../../shared/uploads/upload_controller.dart';
import '../../shared/uploads/upload_policy.dart';
import '../../shared/uploads/upload_repository.dart';
import '../../shared/uploads/upload_tile.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../../shared/widgets/empty_view.dart';
import '../courses/course_badges.dart';
import '../exam/exam_models.dart' show formatScore;
import 'assignment_grade_dialog.dart';
import 'assignment_labels.dart';
import 'assignment_live.dart';
import 'assignment_models.dart';
import 'assignments_repository.dart';
import 'feedback_first_card.dart';

/// Title, deadline, status, description and brief attachments.
class _Brief extends ConsumerWidget {
  const _Brief({required this.assignment, this.maxBodyLines});
  final Assignment assignment;
  final int? maxBodyLines;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final a = assignment;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: Text(a.title, style: theme.textTheme.titleLarge)),
            const SizedBox(width: 8),
            HwStatusChip(status: a.status),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          [hwDueLabel(l10n, a.dueAt), if (a.maxScore != null) l10n.hwFullMarksOf(formatScore(a.maxScore))].join(' · '),
          key: const ValueKey('hw-due'),
          style: theme.textTheme.bodyMedium,
        ),
        if (a.filesExpireAt != null && a.status != 'draft') ...[
          const SizedBox(height: 2),
          Text(
            a.filesExpired ? l10n.hwFilesExpired : l10n.hwFilesExpireOn(dateTime(a.filesExpireAt!).split(' ').first),
            key: const ValueKey('hw-files-expiry'),
            style: theme.textTheme.bodySmall,
          ),
        ],
        if (a.body.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(a.body, maxLines: maxBodyLines, overflow: maxBodyLines == null ? null : TextOverflow.ellipsis),
        ],
        if (a.attachments.isNotEmpty) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final f in a.attachments)
                UChip(
                  key: ValueKey('hw-attachment-${f.fileId}'),
                  icon: AppIcons.paperclip,
                  label: f.displayName,
                  onSelected: (_) => downloadFile(context, ref, fileId: f.fileId, name: f.displayName),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

/// T-HW-01 staff view: brief, publish / close / edit / delete, and who submitted what and when, with
/// each file downloadable. T-HW-03: each submission can be graded (score when the assignment has full
/// marks, feedback always) and the scores released to students.
class AssignmentStaffPage extends ConsumerStatefulWidget {
  const AssignmentStaffPage({super.key, required this.courseId, required this.assignment, this.embedded = false, this.onDeleted});
  final String courseId;
  final Assignment assignment;

  /// Shown in the right pane of the two-pane tab: no back button, and a delete tells [onDeleted] instead of popping.
  final bool embedded;
  final VoidCallback? onDeleted;

  @override
  ConsumerState<AssignmentStaffPage> createState() => _AssignmentStaffPageState();
}

class _AssignmentStaffPageState extends ConsumerState<AssignmentStaffPage> {
  late final PagedController<SubmissionRow> _rows = PagedController(
    (cursor) => ref.read(assignmentsRepositoryProvider).submissions(widget.assignment.id, cursor: cursor),
  );
  bool _busy = false;
  Object? _error;
  StreamSubscription<ContentEvent>? _sub;

  @override
  void initState() {
    super.initState();
    // The roster is at most a few hundred rows: load them all so the count is right.
    _rows.loadAll();
    // A student's hand-in or another teacher's grade changes that row in place (docs/02-SDD.md 9.4.3); nothing moves.
    _sub = ref
        .read(liveProvider(widget.courseId).notifier)
        .events
        .map(ContentEvent.parse)
        .where((e) => e != null && e.type == 'submission.changed')
        .cast<ContentEvent>()
        .listen(_onLive);
  }

  void _onLive(ContentEvent e) {
    if (!mounted || !_rows.done) return;
    final next = foldSubmissionRows(_rows.items, e, assignmentId: widget.assignment.id);
    if (identical(next, _rows.items)) return;
    for (var i = 0; i < next.length; i++) {
      if (!identical(next[i], _rows.items[i])) _rows.replaceWhere((x) => x.userId == next[i].userId, next[i]);
    }
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    _rows.dispose();
    super.dispose();
  }

  Future<void> _setStatus(String status) async {
    final l10n = AppLocalizations.of(context);
    if (status == 'closed' && !await confirm(context, title: l10n.hwClose, message: l10n.hwCloseConfirm, confirmLabel: l10n.hwClose)) {
      return;
    }
    await _act(() => ref.read(assignmentsRepositoryProvider).update(widget.assignment.id, rev: widget.assignment.rev ?? 0, status: status));
  }

  /// S-HW-02: students see their score and feedback only once released.
  Future<void> _setReleased(bool released) async {
    final l10n = AppLocalizations.of(context);
    final label = released ? l10n.hwRelease : l10n.hwUnrelease;
    // Handed in but not scored yet counts as 0 once released (SDD §22.26): say so before releasing.
    final max = widget.assignment.maxScore;
    final ungraded = max == null || !_rows.done ? 0 : _rows.items.where((r) => r.submitted && !r.gradedFor(max)).length;
    final message = released
        ? [l10n.hwReleaseConfirm, if (ungraded > 0) l10n.hwReleaseUngraded(ungraded)].join('\n\n')
        : l10n.hwUnreleaseConfirm;
    if (!await confirm(context, title: label, message: message, confirmLabel: label)) {
      return;
    }
    await _act(
      () => ref.read(assignmentsRepositoryProvider).update(widget.assignment.id, rev: widget.assignment.rev ?? 0, scoresReleased: released),
    );
  }

  Future<void> _grade(SubmissionRow r) async {
    final saved = await showHwGradeDialog(context, assignment: widget.assignment, row: r);
    if (saved == null || !mounted) return;
    _rows.replaceWhere((x) => x.userId == r.userId, saved);
  }

  Future<void> _delete() async {
    final l10n = AppLocalizations.of(context);
    if (!await confirm(context, title: l10n.delete, message: l10n.hwDeleteConfirm, confirmLabel: l10n.delete, destructive: true)) return;
    if (await _act(() => ref.read(assignmentsRepositoryProvider).delete(widget.assignment.id)) && mounted) {
      if (widget.embedded) {
        widget.onDeleted?.call();
      } else {
        context.pop();
      }
    }
  }

  Future<bool> _act(Future<Object?> Function() f) async {
    final container = ProviderScope.containerOf(context, listen: false);
    final courseId = widget.courseId;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await f();
      container.invalidate(assignmentsProvider(courseId));
      return true;
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
      // A stale rev: show the server copy.
      container.invalidate(assignmentsProvider(courseId));
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final a = widget.assignment;
    final stored = a.storedStatus ?? a.status;
    // Nothing is replayed after a reconnect, and a hint for this scope has no rows: read the list again (0..2 s).
    ref.listen(liveProvider(widget.courseId).select((s) => s.reconnectRevision), (prev, next) {
      if (prev != null && next != prev) spreadChanged('${widget.courseId}/submissions/${a.id}', () => mounted ? _rows.reload() : null);
    });
    listenCourseChanged(ref, widget.courseId, 'submissions', _rows.reload, active: () => mounted);
    // Students who joined (or left) the course appear (disappear) in the list without a blank in between (SDD 9.4.4).
    listenCourseChanged(ref, widget.courseId, 'roster', () => _rows.refresh((r) => r.userId), active: () => mounted);
    return UPage(
      automaticallyImplyLeading: !widget.embedded,
      title: Text(l10n.hwSubmissions),
      actions: [
        UIconButton(
          key: const ValueKey('hw-edit'),
          tooltip: l10n.hwEdit,
          onPressed: _busy ? null : () => context.push('/courses/${widget.courseId}/assignments/${a.id}/edit'),
          icon: AppIcons.pencil,
        ),
        UIconButton(key: const ValueKey('hw-delete'), tooltip: l10n.delete, onPressed: _busy ? null : _delete, icon: AppIcons.trash2),
      ],
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Brief(assignment: a, maxBodyLines: 4),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (stored == 'draft')
                      UButton(
                        key: const ValueKey('hw-publish'),
                        onPressed: _busy ? null : () => _setStatus('published'),
                        icon: AppIcons.send,
                        label: Text(l10n.hwPublish),
                      ),
                    if (a.status == 'published')
                      UButton.secondary(
                        key: const ValueKey('hw-close'),
                        onPressed: _busy ? null : () => _setStatus('closed'),
                        icon: AppIcons.lock,
                        label: Text(l10n.hwClose),
                      ),
                    if (stored != 'draft')
                      a.scoresReleased
                          ? UButton.secondary(
                              key: const ValueKey('hw-unrelease'),
                              onPressed: _busy ? null : () => _setReleased(false),
                              icon: AppIcons.eyeOff,
                              label: Text(l10n.hwUnrelease),
                            )
                          : UButton.secondary(
                              key: const ValueKey('hw-release'),
                              onPressed: _busy ? null : () => _setReleased(true),
                              icon: AppIcons.eye,
                              label: Text(l10n.hwRelease),
                            ),
                    if (stored != 'draft' && a.filesExpireAt != null && !a.filesExpired)
                      UMenuButton<String>(
                        key: const ValueKey('hw-more'),
                        tooltip: l10n.hwMoreOptions,
                        items: [
                          UMenuItem(key: const ValueKey('hw-keep-files'), value: 'keep', label: l10n.hwKeepFiles, icon: AppIcons.archive),
                        ],
                        onSelected: (_) {
                          if (!_busy) unawaited(_act(() => ref.read(assignmentsRepositoryProvider).keepFiles(a.id)));
                        },
                      ),
                    if (stored != 'draft' && a.scored && (!a.scoresReleased || a.feedbackFirst != null))
                      UButton.secondary(
                        key: const ValueKey('hw-feedback-first'),
                        onPressed: _busy ? null : () => context.push('/courses/${widget.courseId}/assignments/${a.id}/feedback-first'),
                        icon: AppIcons.messageSquareText,
                        label: Text(a.feedbackFirst != null ? l10n.hwFfOnLabel : l10n.hwFfTitle),
                      ),
                  ],
                ),
                if (stored != 'draft') ...[
                  const SizedBox(height: 4),
                  Text(
                    a.scoresReleased ? l10n.hwReleased : l10n.hwNotReleased,
                    key: const ValueKey('hw-release-state'),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
                if (_error != null) ...[const SizedBox(height: 8), ErrorBanner(error: _error)],
                const SizedBox(height: 8),
                ListenableBuilder(
                  listenable: _rows,
                  builder: (context, _) => Semantics(
                    liveRegion: true,
                    child: Text(
                      _rows.done
                          ? [
                              l10n.hwSubmittedCount(_rows.items.where((r) => r.submitted).length, _rows.items.length),
                              l10n.hwGradedCount(
                                _rows.items.where((r) => r.submitted && r.gradedFor(a.maxScore)).length,
                                _rows.items.where((r) => r.submitted).length,
                              ),
                            ].join(' · ')
                          : '',
                      key: const ValueKey('hw-count'),
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const RuleDivider(height: 1),
          Expanded(
            child: PagedListView<SubmissionRow>(
              controller: _rows,
              padding: EdgeInsets.zero,
              empty: EmptyView(key: const ValueKey('hw-no-students'), icon: AppIcons.users, message: l10n.hwNoStudents),
              itemBuilder: (context, r) =>
                  _SubmissionTile(row: r, assignment: a, onGrade: _busy ? null : () => _grade(r), onReload: _rows.reload),
            ),
          ),
        ],
      ),
    );
  }
}

class _SubmissionTile extends ConsumerWidget {
  const _SubmissionTile({required this.row, required this.assignment, this.onGrade, this.onReload});
  final SubmissionRow row;
  final Assignment assignment;

  /// Null while busy; only submitted rows can be graded.
  final VoidCallback? onGrade;

  /// A row whose files changed since the list was read (a hand-in pushed over the socket): reads the list again.
  final VoidCallback? onReload;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final r = row;
    final who = [if (r.seatNo != null) '${r.seatNo}', ?r.studentNo, r.displayName].join(' ');
    final fileId = r.fileId;
    final max = assignment.maxScore;
    final grade = !r.submitted
        ? null
        : !r.graded
        ? l10n.hwNotGraded
        : [
            if (max != null) r.score == null ? l10n.hwNotGraded : l10n.hwScoreOf(formatScore(r.score), formatScore(max)),
            if (r.feedback.isNotEmpty) l10n.hwFeedbackLine(r.feedback),
          ].join(' · ');
    final regrade = r.submitted && r.resubmittedAfterGrade;
    return URow(
      key: ValueKey('sub-${r.userId}'),
      leading: Icon(
        !r.submitted
            ? AppIcons.circle
            : regrade
            ? AppIcons.refreshCw
            : AppIcons.circleCheck,
        key: regrade ? ValueKey('sub-regrade-icon-${r.userId}') : null,
        color: !r.submitted
            ? theme.colorScheme.outline
            : regrade
            ? theme.colorScheme.error
            : theme.colorScheme.primary,
      ),
      title: Text(who),
      subtitle: _subtitle(
        context,
        regrade: regrade,
        text: r.submitted
            ? [
                if (r.submittedAt != null) l10n.hwSubmittedAt(dateTime(r.submittedAt!), r.version ?? 1),
                if (!r.filesStale)
                  if (r.allFiles.length > 1)
                    l10n.hwFileCount(r.allFiles.length)
                  else
                    [?r.fileName, if (r.sizeBytes != null) formatBytes(r.sizeBytes!)].join(' · '),
                ?grade,
              ].join('\n')
            : l10n.hwNotSubmitted,
      ),
      threeLine: r.submitted,
      onTap: r.submitted ? onGrade : null,
      trailing: r.filesStale
          ? UIconButton(key: ValueKey('sub-stale-${r.userId}'), tooltip: l10n.hwFilesStale, onPressed: onReload, icon: AppIcons.refreshCw)
          : fileId == null
          ? null
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                UIconButton(key: ValueKey('sub-grade-${r.userId}'), tooltip: l10n.hwGrade, onPressed: onGrade, icon: AppIcons.pencil),
                if (r.allFiles.length > 1)
                  UMenuButton<HwFile>(
                    key: ValueKey('sub-download-${r.userId}'),
                    tooltip: l10n.uploadDownload,
                    icon: AppIcons.download,
                    items: [for (final f in r.allFiles) UMenuItem(value: f, label: f.name ?? f.fileId, icon: AppIcons.paperclip)],
                    onSelected: (f) =>
                        downloadFile(context, ref, fileId: f.fileId, name: f.name ?? '${r.studentNo ?? r.userId}-${f.fileId}'),
                  )
                else
                  UIconButton(
                    key: ValueKey('sub-download-${r.userId}'),
                    tooltip: l10n.uploadDownload,
                    onPressed: () => downloadFile(context, ref, fileId: fileId, name: r.fileName ?? '${r.studentNo ?? r.userId}-$fileId'),
                    icon: AppIcons.download,
                  ),
              ],
            ),
    );
  }
}

/// The row's lines; a submission that came in after it was graded gets its own coloured notice, so it is not missed.
Widget _subtitle(BuildContext context, {required bool regrade, required String text}) {
  final l10n = AppLocalizations.of(context);
  final scheme = Theme.of(context).colorScheme;
  final plain = Text(text, maxLines: 4, overflow: TextOverflow.ellipsis);
  if (!regrade) return plain;
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      plain,
      const SizedBox(height: 4),
      DecoratedBox(
        decoration: BoxDecoration(color: scheme.errorContainer, borderRadius: BorderRadius.circular(6)),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(AppIcons.refreshCw, size: 14, color: scheme.onErrorContainer),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  l10n.hwResubmitted,
                  key: const ValueKey('sub-regrade-note'),
                  style: TextStyle(color: scheme.onErrorContainer, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
        ),
      ),
    ],
  );
}

/// S-HW-01 student view: brief, own submission, upload / re-upload while open (the new file replaces the
/// old one), and the past-due state where uploading is no longer possible (D-15).
class AssignmentStudentPage extends ConsumerStatefulWidget {
  const AssignmentStudentPage({super.key, required this.courseId, required this.assignment});
  final String courseId;
  final Assignment assignment;

  @override
  ConsumerState<AssignmentStudentPage> createState() => _AssignmentStudentPageState();
}

class _AssignmentStudentPageState extends ConsumerState<AssignmentStudentPage> {
  late final UploadController _upload;
  MySubmission? _mine;
  bool _submitting = false;
  Object? _error;

  /// Uploaded and waiting for 「提交」: the whole submission is handed in at once, not file by file.
  final List<_Staged> _staged = [];

  /// Set when the server says the deadline passed while the page was open.
  bool _pastDue = false;

  @override
  void initState() {
    super.initState();
    _upload = UploadController(
      repository: ref.read(uploadRepositoryProvider),
      policy: ref.read(uploadPolicyProvider),
      purpose: UploadPurpose.assignmentSubmission,
      courseId: widget.courseId,
    );
    _mine = widget.assignment.mySubmission;
  }

  @override
  void didUpdateWidget(AssignmentStudentPage old) {
    super.didUpdateWidget(old);
    final fresh = widget.assignment.mySubmission;
    // Another assignment shown in the same place: its own submission, whatever the version.
    if (old.assignment.id != widget.assignment.id) {
      _mine = fresh;
      _staged.clear();
    } else if (fresh != null && (_mine == null || fresh.version >= _mine!.version)) {
      _mine = fresh;
    }
  }

  @override
  void dispose() {
    _upload.dispose();
    super.dispose();
  }

  Future<void> _pickAndUpload() async {
    final f = await pickUploadFile(context, ref);
    if (f == null || !mounted) return;
    setState(() => _error = null);
    await _stage(f.name, f.size, await _upload.start(f));
  }

  Future<void> _retryUpload() async {
    final f = _upload.file;
    await _stage(f?.name, f?.size, await _upload.retry());
  }

  /// A finished upload joins the list; the uploader is free for the next file.
  Future<void> _stage(String? name, int? size, String? id) async {
    if (id == null || !mounted) return;
    setState(() => _staged.add(_Staged(id, name ?? id, size)));
    _upload.reset();
  }

  Future<void> _submit() async {
    if (!mounted || _submitting || _staged.isEmpty) return;
    final container = ProviderScope.containerOf(context, listen: false);
    final l10n = AppLocalizations.of(context);
    final toast = UToaster.of(context);
    final handedIn = List<_Staged>.of(_staged);
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final mine = await ref.read(assignmentsRepositoryProvider).submit(widget.assignment.id, [for (final f in handedIn) f.fileId]);
      // 作業's count drops by this one.
      unawaited(container.read(courseBadgesProvider(widget.assignment.courseId).notifier).refresh());
      if (!mounted) return;
      setState(() {
        // A released grade stays (it now belongs to the earlier submission, S-HW-02) until the teacher regrades.
        _mine = MySubmission(
          fileId: mine.fileId,
          files: [for (final f in handedIn) HwFile(fileId: f.fileId, name: f.name, sizeBytes: f.size)],
          submittedAt: mine.submittedAt,
          version: mine.version,
          grade: _mine?.grade,
        );
        _staged.clear();
      });
      toast.show(l10n.hwSubmitDone);
      ref.invalidate(assignmentsProvider(widget.courseId));
    } on Object catch (e) {
      if (!mounted) return;
      final code = e is AppError ? e.code : null;
      setState(() {
        _error = e;
        if (code == 'hw.errPastDue') {
          _pastDue = true;
          _staged.clear();
        }
        if (code == 'hw.errFileInvalid') _staged.clear();
      });
      if (code == 'hw.errPastDue') ref.invalidate(assignmentsProvider(widget.courseId));
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final a = widget.assignment;
    final open = !_pastDue && a.acceptsSubmissions(DateTime.now());
    final mine = _mine;
    return UPage(
      title: Text(l10n.tabAssignments),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Brief(assignment: a),
                const RuleDivider(height: 32),
                Text(l10n.hwMySubmission, style: theme.textTheme.titleMedium),
                const SizedBox(height: 8),
                if (mine == null)
                  Text(open ? l10n.hwNotSubmitted : l10n.hwMissed, key: const ValueKey('hw-my-state'))
                else
                  UCard(
                    key: const ValueKey('hw-my-submission'),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        URow(
                          leading: Icon(AppIcons.clipboardCheck, color: theme.colorScheme.primary),
                          title: Text(l10n.hwSubmitted),
                          subtitle: Text(
                            mine.submittedAt == null
                                ? l10n.hwVersion(mine.version)
                                : l10n.hwSubmittedAt(dateTime(mine.submittedAt!), mine.version),
                          ),
                          trailing: mine.allFiles.length == 1
                              ? UIconButton(
                                  key: const ValueKey('hw-my-download'),
                                  tooltip: l10n.uploadDownload,
                                  onPressed: () => downloadFile(context, ref, fileId: mine.fileId, name: '${a.title}-v${mine.version}'),
                                  icon: AppIcons.download,
                                )
                              : null,
                        ),
                        if (mine.allFiles.length > 1)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                            child: Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              children: [
                                for (final f in mine.allFiles)
                                  UChip(
                                    key: ValueKey('hw-my-file-${f.fileId}'),
                                    icon: AppIcons.paperclip,
                                    label: f.name ?? f.fileId,
                                    onSelected: (_) => downloadFile(context, ref, fileId: f.fileId, name: f.name ?? f.fileId),
                                  ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                if (mine != null && (a.scored || mine.grade != null)) ...[
                  const SizedBox(height: 16),
                  Text(l10n.hwMyGrade, style: theme.textTheme.titleMedium),
                  const SizedBox(height: 8),
                  if (a.feedbackFirst != null && !a.scoresReleased && mine.grade == null && (mine.feedbackFirst?.graded ?? false))
                    FeedbackFirstCard(key: ValueKey('hw-ff-${a.id}'), courseId: widget.courseId, assignment: a)
                  else
                    _MyGrade(assignment: a, grade: mine.grade, submittedAt: mine.submittedAt),
                ],
                const SizedBox(height: 16),
                if (!open)
                  Container(
                    key: const ValueKey('hw-past-due'),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: theme.colorScheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(8)),
                    child: Row(
                      children: [
                        const Icon(AppIcons.lockKeyhole),
                        const SizedBox(width: 12),
                        Expanded(child: Text(l10n.hwPastDue)),
                      ],
                    ),
                  )
                else ...[
                  for (final f in _staged)
                    URow(
                      key: ValueKey('hw-staged-${f.fileId}'),
                      padding: EdgeInsets.zero,
                      leading: const Icon(AppIcons.paperclip),
                      title: Text(f.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: f.size == null ? null : Text(formatBytes(f.size!)),
                      trailing: UIconButton(
                        key: ValueKey('hw-staged-remove-${f.fileId}'),
                        tooltip: l10n.hwRemoveFile,
                        onPressed: _submitting ? null : () => setState(() => _staged.remove(f)),
                        icon: AppIcons.x,
                      ),
                    ),
                  UploadTile(controller: _upload, onRetry: _retryUpload),
                  const SizedBox(height: 8),
                  ListenableBuilder(
                    listenable: _upload,
                    builder: (context, _) {
                      final uploading = _upload.busy;
                      final full = _staged.length >= maxSubmissionFiles;
                      return Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          UButton.secondary(
                            key: const ValueKey('hw-upload'),
                            onPressed: uploading || _submitting || full ? null : _pickAndUpload,
                            busy: uploading,
                            icon: AppIcons.fileUp,
                            label: Text(l10n.hwAddFile),
                          ),
                          UButton(
                            key: const ValueKey('hw-submit'),
                            onPressed: uploading || _submitting || _staged.isEmpty ? null : _submit,
                            busy: _submitting,
                            icon: AppIcons.send,
                            label: Text(mine == null ? l10n.hwSubmit : l10n.hwResubmit),
                          ),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 8),
                  Text(
                    [
                      l10n.uploadMaxSize(formatBytes(ref.watch(uploadPolicyProvider).homeworkMaxBytes)),
                      l10n.hwFilesLimit(maxSubmissionFiles),
                      if (mine != null) l10n.hwReuploadHint,
                    ].join('\n'),
                    style: theme.textTheme.bodySmall,
                  ),
                ],
                if (_error != null) ...[const SizedBox(height: 12), ErrorBanner(error: _error)],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A file uploaded for the submission that is not handed in yet.
class _Staged {
  const _Staged(this.fileId, this.name, this.size);
  final String fileId;
  final String name;
  final int? size;
}

/// S-HW-02: the released score and feedback, or a note that the teacher has not released them yet.
class _MyGrade extends StatelessWidget {
  const _MyGrade({required this.assignment, required this.grade, this.submittedAt});
  final Assignment assignment;
  final HwGrade? grade;

  /// When this (latest) submission was handed in: a grade given before it is for an earlier one.
  final int? submittedAt;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final g = grade;
    if (g == null) {
      // Released but this submission is not graded yet: not "once released".
      if (assignment.scoresReleased) {
        return Text(l10n.hwNotGraded, key: const ValueKey('hw-grade-not-yet'), style: theme.textTheme.bodyMedium);
      }
      return Text(l10n.hwGradePending, key: const ValueKey('hw-grade-pending'), style: theme.textTheme.bodyMedium);
    }
    final max = assignment.maxScore;
    final previous = g.gradedAt != null && submittedAt != null && submittedAt! > g.gradedAt!;
    return UCard(
      key: const ValueKey('hw-my-grade'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (max != null)
              Text(
                g.score == null ? l10n.hwNotGraded : l10n.hwScoreOf(formatScore(g.score), formatScore(max)),
                key: const ValueKey('hw-my-score'),
                style: theme.textTheme.headlineSmall,
              ),
            if (g.feedback.isNotEmpty) ...[
              if (max != null) const SizedBox(height: 8),
              Text(l10n.hwFeedback, style: theme.textTheme.labelLarge),
              const SizedBox(height: 4),
              SelectableText(g.feedback, key: const ValueKey('hw-my-feedback')),
            ],
            if (previous) ...[
              const SizedBox(height: 8),
              Text(
                l10n.hwGradeForPrevious,
                key: const ValueKey('hw-grade-previous'),
                style: theme.textTheme.bodySmall?.copyWith(color: context.appColors.muted),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
