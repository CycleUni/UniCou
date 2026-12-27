import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart' show XFile;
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
import '../../shared/uploads/file_drop_area.dart';
import '../../shared/uploads/file_source.dart';
import '../../shared/uploads/upload_controller.dart';
import '../../shared/uploads/upload_policy.dart';
import '../../shared/uploads/upload_repository.dart';
import '../../shared/uploads/upload_tile.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../../shared/widgets/empty_view.dart';
import '../ai_changes/ai_changes_repository.dart' show listenAiUndone;
import '../ai_changes/ai_mark.dart';
import '../courses/course_badges.dart';
import '../courses/courses_repository.dart' show courseZoneProvider;
import '../exam/exam_models.dart' show formatScore;
import '../grades/grades_repository.dart';
import 'assignment_grade_dialog.dart';
import 'assignment_labels.dart';
import 'assignment_links.dart';
import 'assignment_live.dart';
import 'assignment_models.dart';
import 'assignments_repository.dart';
import 'feedback_first_card.dart';

/// Title, deadline, status, description and brief attachments.
class _Brief extends ConsumerWidget {
  const _Brief({required this.courseId, required this.assignment, this.maxBodyLines});
  final String courseId;
  final Assignment assignment;
  final int? maxBodyLines;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final zone = ref.watch(courseZoneProvider(courseId));
    final a = assignment;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: AiMarked(
                courseId: courseId,
                target: 'assignment',
                id: a.id,
                child: Text(a.title, style: theme.textTheme.titleLarge),
              ),
            ),
            const SizedBox(width: 8),
            HwStatusChip(status: a.status),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          [hwDueLabel(l10n, a.dueAt, zone), if (a.maxScore != null) l10n.hwFullMarksOf(formatScore(a.maxScore))].join(' · '),
          key: const ValueKey('hw-due'),
          style: theme.textTheme.bodyMedium,
        ),
        if (a.filesExpireAt != null && a.status != 'draft') ...[
          const SizedBox(height: 2),
          Text(
            a.filesExpired ? l10n.hwFilesExpired : l10n.hwFilesExpireOn(zone.date(a.filesExpireAt!)),
            key: const ValueKey('hw-files-expiry'),
            style: theme.textTheme.bodyMedium,
          ),
        ],
        if (a.body.isNotEmpty) ...[
          const SizedBox(height: 12),
          if (maxBodyLines == null) USelectableText(a.body) else Text(a.body, maxLines: maxBodyLines, overflow: TextOverflow.ellipsis),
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

  /// Busy per action (`status`, `release`, `delete`, `keep`), never one lock for the whole page.
  final Set<String> _busy = {};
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

  /// Instant-effect optimistic update: flip the row in the list provider at once (this page and
  /// the list both read it), send in the background, replace with the server copy on success,
  /// roll back with a toast on failure. No whole-list re-read either way.
  void _optimistic(String action, Assignment flipped, Future<Assignment> Function() request) {
    if (_busy.contains(action)) return;
    final prev = widget.assignment;
    final l10n = AppLocalizations.of(context);
    final toast = UToaster.of(context);
    final notifier = ref.read(assignmentsProvider(widget.courseId).notifier);
    setState(() {
      _busy.add(action);
      _error = null;
    });
    notifier.patch(flipped);
    unawaited(
      request()
          .then((server) => notifier.patch(server))
          .catchError((Object e) {
            notifier.patch(prev);
            toast.showError(l10n, e);
            if (mounted) setState(() => _error = e);
          })
          .whenComplete(() {
            if (mounted) setState(() => _busy.remove(action));
          }),
    );
  }

  Future<void> _setStatus(String status) async {
    final l10n = AppLocalizations.of(context);
    if (status == 'closed' && !await confirm(context, title: l10n.hwClose, message: l10n.hwCloseConfirm, confirmLabel: l10n.hwClose)) {
      return;
    }
    if (!mounted) return;
    final a = widget.assignment;
    _optimistic(
      'status',
      a.copyWith(status: status, storedStatus: status),
      () => ref.read(assignmentsRepositoryProvider).update(a.id, rev: a.rev ?? 0, status: status),
    );
  }

  /// Students do not see the course grade, which this score goes into: releasing it here does not change that. Not known: not said.
  Future<bool> _courseGradeHidden() async {
    try {
      final scheme = await ref.read(gradesRepositoryProvider).scheme(widget.assignment.courseId);
      return !scheme.visibleToStudents;
    } on Object {
      return false;
    }
  }

  /// S-HW-02: students see their score and feedback only once released.
  Future<void> _setReleased(bool released) async {
    final l10n = AppLocalizations.of(context);
    final label = released ? l10n.hwRelease : l10n.hwUnrelease;
    // Handed in but not scored yet counts as 0 once released (SDD §22.26): say so before releasing.
    final max = widget.assignment.maxScore;
    final ungraded = max == null || !_rows.done ? 0 : _rows.items.where((r) => r.submitted && !r.gradedFor(max)).length;
    final message = released
        ? [
            l10n.hwReleaseConfirm,
            if (ungraded > 0) l10n.hwReleaseUngraded(ungraded),
            if (await _courseGradeHidden()) l10n.hwReleaseGradeHidden,
          ].join('\n\n')
        : l10n.hwUnreleaseConfirm;
    if (!mounted || !await confirm(context, title: label, message: message, confirmLabel: label)) {
      return;
    }
    if (!mounted) return;
    final a = widget.assignment;
    _optimistic(
      'release',
      a.copyWith(scoresReleased: released),
      () => ref.read(assignmentsRepositoryProvider).update(a.id, rev: a.rev ?? 0, scoresReleased: released),
    );
  }

  Future<void> _grade(SubmissionRow r) async {
    // D52: the dialog can step through the submitted students; each save updates its row at once.
    final saved = await showHwGradeDialog(
      context,
      assignment: widget.assignment,
      row: r,
      rows: [
        for (final x in _rows.items)
          if (x.submitted) x,
      ],
      onSaved: (s) => _rows.replaceWhere((x) => x.userId == s.userId, s),
    );
    if (saved == null || !mounted) return;
    _rows.replaceWhere((x) => x.userId == saved.userId, saved);
  }

  Future<void> _delete() async {
    final l10n = AppLocalizations.of(context);
    if (!await confirm(context, title: l10n.delete, message: l10n.hwDeleteConfirm, confirmLabel: l10n.delete, destructive: true)) return;
    if (!mounted || _busy.contains('delete')) return;
    // Optimistic delete: the row leaves the list and this page leaves at once; the request runs
    // behind it and a failure restores the row with a toast (captured before leaving).
    final a = widget.assignment;
    final toast = UToaster.of(context);
    final notifier = ref.read(assignmentsProvider(widget.courseId).notifier);
    final repo = ref.read(assignmentsRepositoryProvider);
    notifier.remove(a.id);
    unawaited(
      repo.delete(a.id).catchError((Object e) {
        notifier.restore(a);
        toast.showError(l10n, e);
      }),
    );
    if (widget.embedded) {
      widget.onDeleted?.call();
    } else {
      context.pop();
    }
  }

  /// Non-optimistic remainder (keep-files): busy only for itself, no list re-read.
  Future<void> _keepFiles() async {
    if (_busy.contains('keep')) return;
    setState(() {
      _busy.add('keep');
      _error = null;
    });
    try {
      await ref.read(assignmentsRepositoryProvider).keepFiles(widget.assignment.id);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy.remove('keep'));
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
    listenAiUndone(ref, widget.courseId, const {'grade', 'submission'}, _rows.reload);
    // Students who joined (or left) the course appear (disappear) in the list without a blank in between (SDD 9.4.4).
    listenCourseChanged(ref, widget.courseId, 'roster', () => _rows.refresh((r) => r.userId), active: () => mounted);
    return UPage(
      automaticallyImplyLeading: !widget.embedded,
      // Named like the rest of this route; "Submissions" heads the list below.
      title: Text(l10n.tabAssignments),
      showTitle: false,
      actions: [
        UIconButton(
          key: const ValueKey('hw-edit'),
          tooltip: l10n.hwEdit,
          onPressed: () => context.push('/courses/${widget.courseId}/assignments/${a.id}/edit'),
          icon: AppIcons.pencil,
        ),
        UIconButton(
          key: const ValueKey('hw-delete'),
          tooltip: l10n.delete,
          onPressed: _busy.contains('delete') ? null : _delete,
          icon: AppIcons.trash2,
        ),
      ],
      // A wide window: the name and the state of a row stay close enough to read as one line.
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 840),
          child: UHeadBody(
            head: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _Brief(courseId: widget.courseId, assignment: a, maxBodyLines: 4),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          if (stored == 'draft')
                            UButton(
                              key: const ValueKey('hw-publish'),
                              onPressed: _busy.contains('status') ? null : () => _setStatus('published'),
                              icon: AppIcons.send,
                              label: Text(l10n.hwPublish),
                            ),
                          if (a.status == 'published')
                            UButton.secondary(
                              key: const ValueKey('hw-close'),
                              onPressed: _busy.contains('status') ? null : () => _setStatus('closed'),
                              icon: AppIcons.lock,
                              label: Text(l10n.hwClose),
                            ),
                          if (stored != 'draft')
                            a.scoresReleased
                                ? UButton.secondary(
                                    key: const ValueKey('hw-unrelease'),
                                    onPressed: _busy.contains('release') ? null : () => _setReleased(false),
                                    icon: AppIcons.eyeOff,
                                    label: Text(l10n.hwUnrelease),
                                  )
                                : UButton.secondary(
                                    key: const ValueKey('hw-release'),
                                    onPressed: _busy.contains('release') ? null : () => _setReleased(true),
                                    icon: AppIcons.eye,
                                    label: Text(l10n.hwRelease),
                                  ),
                          if (stored != 'draft' && a.filesExpireAt != null && !a.filesExpired)
                            UMenuButton<String>(
                              key: const ValueKey('hw-more'),
                              tooltip: l10n.hwMoreOptions,
                              items: [
                                UMenuItem(
                                  key: const ValueKey('hw-keep-files'),
                                  value: 'keep',
                                  label: l10n.hwKeepFiles,
                                  icon: AppIcons.archive,
                                ),
                              ],
                              onSelected: (_) => unawaited(_keepFiles()),
                            ),
                          if (stored != 'draft' && a.scored && (!a.scoresReleased || a.feedbackFirst != null))
                            UButton.secondary(
                              key: const ValueKey('hw-feedback-first'),
                              onPressed: () => context.push('/courses/${widget.courseId}/assignments/${a.id}/feedback-first'),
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
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ],
                      if (_error != null) ...[const SizedBox(height: 8), ErrorBanner(error: _error)],
                      SectionHeading(l10n.hwSubmissions, padding: const EdgeInsets.only(top: 16, bottom: 8)),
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
              ],
            ),
            body: PagedListView<SubmissionRow>(
              controller: _rows,
              ruled: true,
              // Ruled rows inside the 16 px page margin.
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 88),
              // D22: no submissions can arrive until the roster has students; send the teacher there.
              empty: EmptyView(
                key: const ValueKey('hw-no-students'),
                icon: AppIcons.users,
                message: l10n.hwNoStudents,
                hint: l10n.emptyRosterHint,
                action: UButton(
                  key: const ValueKey('hw-no-students-roster'),
                  onPressed: () => context.go('/courses/${widget.courseId}/roster'),
                  icon: AppIcons.users,
                  label: Text(l10n.emptyGoRoster),
                ),
              ),
              itemBuilder: (context, r) => _SubmissionTile(
                courseId: widget.courseId,
                row: r,
                assignment: a,
                onGrade: _busy.isNotEmpty ? null : () => _grade(r),
                onReload: _rows.reload,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SubmissionTile extends ConsumerWidget {
  const _SubmissionTile({required this.courseId, required this.row, required this.assignment, this.onGrade, this.onReload});
  final String courseId;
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
    final zone = ref.watch(courseZoneProvider(courseId));
    final r = row;
    final who = [if (r.seatNo != null) '${r.seatNo}', ?r.studentNo, r.displayName].join(' ');
    // Everything that can be opened, files first.
    final parts = [
      for (final f in r.allFiles)
        (
          label: f.name ?? f.fileId,
          icon: AppIcons.paperclip,
          open: () => downloadFile(context, ref, fileId: f.fileId, name: f.name ?? '${r.studentNo ?? r.userId}-${f.fileId}'),
        ),
      for (final link in r.links) (label: link, icon: AppIcons.link, open: () => openHwLink(context, ref, link)),
    ];
    final onlyLinks = r.allFiles.isEmpty && r.links.isNotEmpty;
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
    return UListRow(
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
      title: AiMarked(courseId: courseId, target: 'grade', id: '${assignment.id}/${r.userId}', child: Text(who)),
      subtitle: _subtitle(
        context,
        regrade: regrade,
        text: r.submitted
            ? [
                if (r.submittedAt != null) l10n.hwSubmittedAt(zone.text(l10n, r.submittedAt!), r.version ?? 1),
                if (!r.filesStale)
                  [
                    if (r.allFiles.length > 1)
                      l10n.hwFileCount(r.allFiles.length)
                    else ...[
                      ?r.fileName,
                      if (r.sizeBytes != null) formatBytes(r.sizeBytes!),
                    ],
                    if (r.links.length > 1) l10n.hwLinkCount(r.links.length) else ...r.links,
                  ].join(' · '),
                ?grade,
              ].join('\n')
            : l10n.hwNotSubmitted,
      ),
      threeLine: r.submitted,
      onTap: r.submitted ? onGrade : null,
      trailing: r.filesStale
          ? UIconButton(key: ValueKey('sub-stale-${r.userId}'), tooltip: l10n.hwFilesStale, onPressed: onReload, icon: AppIcons.refreshCw)
          : !r.submitted
          ? null
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                UIconButton(key: ValueKey('sub-grade-${r.userId}'), tooltip: l10n.hwGrade, onPressed: onGrade, icon: AppIcons.pencil),
                if (parts.length > 1)
                  UMenuButton<int>(
                    key: ValueKey('sub-download-${r.userId}'),
                    tooltip: r.links.isEmpty ? l10n.uploadDownload : l10n.hwOpenSubmission,
                    icon: onlyLinks ? AppIcons.link : AppIcons.download,
                    items: [for (final (i, p) in parts.indexed) UMenuItem(value: i, label: p.label, icon: p.icon)],
                    onSelected: (i) => parts[i].open(),
                  )
                else if (parts.isNotEmpty)
                  UIconButton(
                    key: ValueKey('sub-download-${r.userId}'),
                    tooltip: onlyLinks ? l10n.hwLinkOpen : l10n.uploadDownload,
                    onPressed: parts.single.open,
                    icon: onlyLinks ? AppIcons.link : AppIcons.download,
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

  /// Uploaded and waiting for "Submit": the whole submission is handed in at once, not file by file.
  final List<_Staged> _staged = [];

  /// Links waiting for "Submit" with them.
  final List<String> _links = [];

  int get _count => _staged.length + _links.length;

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
      _links.clear();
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
    final files = await ref.read(filesPickerFnProvider)();
    var started = 0;
    for (final f in files.take(maxSubmissionFiles - _count)) {
      started++;
      await _uploadFile(f);
      // Failed or cancelled: that file is shown with its retry; the ones after it are not started over it.
      if (!mounted || _upload.file != null) break;
    }
    if (!mounted) return;
    final left = files.length - started;
    if (left > 0) UToaster.of(context).show(AppLocalizations.of(context).hwFilesNotAdded(left));
  }

  Future<void> _uploadFile(PickedFile f) async {
    if (!mounted) return;
    setState(() => _error = null);
    await _stage(f.name, f.size, await _upload.start(f));
  }

  /// Desktop: a file dropped on the page, under the button's own conditions.
  Future<void> _dropped(XFile file, String name) async {
    if (_upload.busy || _submitting || _count >= maxSubmissionFiles) return;
    try {
      await _uploadFile(await PickedFile.of(file, name: name));
    } on Object catch (e) {
      // A folder, or a file that cannot be read.
      if (mounted) setState(() => _error = e);
    }
  }

  /// One button for both; [button] is where its menu opens.
  Future<void> _add(BuildContext button) async {
    final l10n = AppLocalizations.of(context);
    final box = button.findRenderObject()! as RenderBox;
    final picked = await showUMenuAt<VoidCallback>(
      button,
      anchor: box.localToGlobal(Offset.zero) & box.size,
      items: [
        UMenuItem(value: _pickAndUpload, label: l10n.hwAddFile, icon: AppIcons.fileUp),
        UMenuItem(value: _addLink, label: l10n.hwAddLinkItem, icon: AppIcons.link),
      ],
    );
    if (mounted) picked?.value();
  }

  Future<void> _addLink() async {
    final link = await askHwLink(context);
    if (link == null || !mounted || _links.contains(link) || _count >= maxSubmissionFiles) return;
    setState(() => _links.add(link));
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
    if (!mounted || _submitting || _count == 0) return;
    // Handing in again replaces the previous submission whole: say so before it happens (D3).
    if (_mine != null) {
      final l10n = AppLocalizations.of(context);
      if (!await confirm(context, title: l10n.hwResubmit, message: l10n.hwReuploadHint, confirmLabel: l10n.hwResubmit)) return;
      if (!mounted || _submitting || _count == 0) return;
    }
    final container = ProviderScope.containerOf(context, listen: false);
    final l10n = AppLocalizations.of(context);
    final toast = UToaster.of(context);
    final handedIn = List<_Staged>.of(_staged);
    final links = List<String>.of(_links);
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final mine = await ref.read(assignmentsRepositoryProvider).submit(widget.assignment.id, [
        for (final f in handedIn) f.fileId,
      ], links: links);
      // The Assignments count drops by this one.
      unawaited(container.read(courseBadgesProvider(widget.assignment.courseId).notifier).refresh());
      if (!mounted) return;
      setState(() {
        // A released grade stays (it now belongs to the earlier submission, S-HW-02) until the teacher regrades.
        _mine = MySubmission(
          fileId: mine.fileId,
          files: [for (final f in handedIn) HwFile(fileId: f.fileId, name: f.name, sizeBytes: f.size)],
          links: links,
          submittedAt: mine.submittedAt,
          version: mine.version,
          grade: _mine?.grade,
        );
        _staged.clear();
        _links.clear();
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
          _links.clear();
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
    final zone = ref.watch(courseZoneProvider(widget.courseId));
    final a = widget.assignment;
    final open = !_pastDue && a.acceptsSubmissions(DateTime.now());
    final mine = _mine;
    return UPage(
      title: Text(l10n.tabAssignments),
      showTitle: false,
      body: FileDropArea(
        onFile: open ? _dropped : null,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _Brief(courseId: widget.courseId, assignment: a),
                  const RuleDivider(height: 32),
                  Text(l10n.hwMySubmission, style: theme.textTheme.titleMedium),
                  const SizedBox(height: 8),
                  if (mine == null)
                    Text(open ? l10n.hwNotSubmitted : l10n.hwMissed, key: const ValueKey('hw-my-state'))
                  else
                    UObjectCard(
                      key: const ValueKey('hw-my-submission'),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          URow(
                            leading: Icon(AppIcons.clipboardCheck, color: theme.colorScheme.primary),
                            title: Text(l10n.hwSubmitted),
                            subtitle: Text(
                              [
                                if (mine.allFiles.length == 1) ?mine.allFiles.single.name,
                                mine.submittedAt == null
                                    ? l10n.hwVersion(mine.version)
                                    : l10n.hwSubmittedAt(zone.text(l10n, mine.submittedAt!), mine.version),
                              ].join('\n'),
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
                          if (mine.links.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 0, 8, 8),
                              child: Column(
                                children: [for (final link in mine.links) HwLinkRow(key: ValueKey('hw-my-link-$link'), link: link)],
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
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: UObjectRow(
                          key: ValueKey('hw-staged-${f.fileId}'),
                          dense: true,
                          leading: const Icon(AppIcons.paperclip),
                          title: Text(f.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                          // Uploaded is not handed in (D3): every staged file carries the tag until Submit.
                          subtitle: Wrap(
                            spacing: 8,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              PaperTag(l10n.hwStagedTag, key: ValueKey('hw-staged-tag-${f.fileId}'), variant: PaperTagVariant.brick),
                              if (f.size != null) Text(formatBytes(f.size!)),
                            ],
                          ),
                          trailing: UIconButton(
                            key: ValueKey('hw-staged-remove-${f.fileId}'),
                            tooltip: l10n.hwRemoveFile,
                            onPressed: _submitting ? null : () => setState(() => _staged.remove(f)),
                            icon: AppIcons.x,
                          ),
                        ),
                      ),
                    for (final link in _links)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: UObjectRow(
                          key: ValueKey('hw-staged-link-$link'),
                          dense: true,
                          leading: const Icon(AppIcons.link),
                          title: Text(link, maxLines: 2, overflow: TextOverflow.ellipsis),
                          subtitle: Wrap(children: [PaperTag(l10n.hwStagedTag, variant: PaperTagVariant.brick)]),
                          trailing: UIconButton(
                            key: ValueKey('hw-staged-link-remove-$link'),
                            tooltip: l10n.hwRemoveFile,
                            onPressed: _submitting ? null : () => setState(() => _links.remove(link)),
                            icon: AppIcons.x,
                          ),
                        ),
                      ),
                    UploadTile(controller: _upload, onRetry: _retryUpload),
                    if (_count > 0) ...[
                      const SizedBox(height: 8),
                      Text(
                        l10n.hwStagedHint,
                        key: const ValueKey('hw-staged-hint'),
                        style: theme.textTheme.bodyMedium?.copyWith(color: context.appColors.brick),
                      ),
                    ],
                    const SizedBox(height: 8),
                    ListenableBuilder(
                      listenable: _upload,
                      builder: (context, _) {
                        final uploading = _upload.busy;
                        final full = _count >= maxSubmissionFiles;
                        return Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Builder(
                              builder: (context) => UButton.secondary(
                                key: const ValueKey('hw-add'),
                                onPressed: uploading || _submitting || full ? null : () => _add(context),
                                busy: uploading,
                                icon: AppIcons.plus,
                                label: Text(l10n.hwAdd),
                              ),
                            ),
                            UButton(
                              key: const ValueKey('hw-submit'),
                              onPressed: uploading || _submitting || _count == 0 ? null : _submit,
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
                      style: theme.textTheme.bodyMedium,
                    ),
                    const FileDropHint(textAlign: TextAlign.start),
                  ],
                  if (_error != null) ...[const SizedBox(height: 12), ErrorBanner(error: _error)],
                ],
              ),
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
    return UObjectCard(
      key: const ValueKey('hw-my-grade'),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (max != null)
            Text(
              g.score == null ? l10n.hwNotGraded : l10n.hwScoreOf(formatScore(g.score), formatScore(max)),
              key: const ValueKey('hw-my-score'),
              style: theme.textTheme.headlineSmall?.numerals,
            ),
          if (g.feedback.isNotEmpty) ...[
            if (max != null) const SizedBox(height: 8),
            Text(l10n.hwFeedback, style: theme.textTheme.labelLarge),
            const SizedBox(height: 4),
            USelectableText(g.feedback, key: const ValueKey('hw-my-feedback')),
          ],
          if (previous) ...[
            const SizedBox(height: 8),
            Text(
              l10n.hwGradeForPrevious,
              key: const ValueKey('hw-grade-previous'),
              style: theme.textTheme.bodyMedium?.copyWith(color: context.appColors.muted),
            ),
          ],
        ],
      ),
    );
  }
}
