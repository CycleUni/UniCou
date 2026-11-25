import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/app_error.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/paging/paged.dart';
import '../../shared/uploads/file_download.dart';
import '../../shared/uploads/upload_controller.dart';
import '../../shared/uploads/upload_policy.dart';
import '../../shared/uploads/upload_repository.dart';
import '../../shared/uploads/upload_tile.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../../shared/widgets/empty_view.dart';
import 'assignment_labels.dart';
import 'assignment_models.dart';
import 'assignments_repository.dart';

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
        Text(hwDueLabel(l10n, a.dueAt), key: const ValueKey('hw-due'), style: theme.textTheme.bodyMedium),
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
                ActionChip(
                  key: ValueKey('hw-attachment-${f.fileId}'),
                  avatar: const Icon(Icons.attach_file, size: 18),
                  label: Text(f.displayName),
                  onPressed: () => downloadFile(context, ref, fileId: f.fileId, name: f.displayName),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

/// T-HW-01 staff view: brief, publish / close / edit / delete, and who submitted what and when, with
/// each file downloadable.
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

  @override
  void initState() {
    super.initState();
    // The roster is at most a few hundred rows: load them all so the count is right.
    _rows.loadAll();
  }

  @override
  void dispose() {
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
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await f();
      ref.invalidate(assignmentsProvider(widget.courseId));
      return true;
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
      // A stale rev: show the server copy.
      ref.invalidate(assignmentsProvider(widget.courseId));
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
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: !widget.embedded,
        title: Text(l10n.hwSubmissions),
        actions: [
          IconButton(
            key: const ValueKey('hw-edit'),
            tooltip: l10n.hwEdit,
            onPressed: _busy ? null : () => context.push('/courses/${widget.courseId}/assignments/${a.id}/edit'),
            icon: const Icon(Icons.edit_outlined),
          ),
          IconButton(
            key: const ValueKey('hw-delete'),
            tooltip: l10n.delete,
            onPressed: _busy ? null : _delete,
            icon: const Icon(Icons.delete_outline),
          ),
        ],
      ),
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
                      FilledButton.icon(
                        key: const ValueKey('hw-publish'),
                        onPressed: _busy ? null : () => _setStatus('published'),
                        icon: const Icon(Icons.send_outlined),
                        label: Text(l10n.hwPublish),
                      ),
                    if (a.status == 'published')
                      OutlinedButton.icon(
                        key: const ValueKey('hw-close'),
                        onPressed: _busy ? null : () => _setStatus('closed'),
                        icon: const Icon(Icons.lock_outline),
                        label: Text(l10n.hwClose),
                      ),
                  ],
                ),
                if (_error != null) ...[const SizedBox(height: 8), ErrorBanner(error: _error)],
                const SizedBox(height: 8),
                ListenableBuilder(
                  listenable: _rows,
                  builder: (context, _) => Text(
                    _rows.done ? l10n.hwSubmittedCount(_rows.items.where((r) => r.submitted).length, _rows.items.length) : '',
                    key: const ValueKey('hw-count'),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: PagedListView<SubmissionRow>(
              controller: _rows,
              padding: EdgeInsets.zero,
              empty: EmptyView(key: const ValueKey('hw-no-students'), icon: Icons.people_outline, message: l10n.hwNoStudents),
              itemBuilder: (context, r) => _SubmissionTile(row: r),
            ),
          ),
        ],
      ),
    );
  }
}

class _SubmissionTile extends ConsumerWidget {
  const _SubmissionTile({required this.row});
  final SubmissionRow row;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final r = row;
    final who = [if (r.seatNo != null) '${r.seatNo}', ?r.studentNo, r.displayName].join(' ');
    final fileId = r.fileId;
    return ListTile(
      key: ValueKey('sub-${r.userId}'),
      leading: Icon(
        r.submitted ? Icons.check_circle : Icons.radio_button_unchecked,
        color: r.submitted ? theme.colorScheme.primary : theme.colorScheme.outline,
      ),
      title: Text(who),
      subtitle: Text(
        r.submitted
            ? [
                if (r.submittedAt != null) l10n.hwSubmittedAt(dateTime(r.submittedAt!), r.version ?? 1),
                [?r.fileName, if (r.sizeBytes != null) formatBytes(r.sizeBytes!)].join(' · '),
              ].join('\n')
            : l10n.hwNotSubmitted,
      ),
      isThreeLine: r.submitted,
      trailing: fileId == null
          ? null
          : IconButton(
              key: ValueKey('sub-download-${r.userId}'),
              tooltip: l10n.uploadDownload,
              onPressed: () => downloadFile(context, ref, fileId: fileId, name: r.fileName ?? '${r.studentNo ?? r.userId}-$fileId'),
              icon: const Icon(Icons.download),
            ),
    );
  }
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

  /// Committed but not yet attached (the submit call failed) — retried without uploading again.
  String? _pendingFileId;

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
    if (fresh != null && (_mine == null || fresh.version >= _mine!.version)) _mine = fresh;
  }

  @override
  void dispose() {
    _upload.dispose();
    super.dispose();
  }

  Future<void> _pickAndUpload() async {
    final f = await pickUploadFile(context, ref);
    if (f == null || !mounted) return;
    setState(() {
      _error = null;
      _pendingFileId = null;
    });
    final id = await _upload.start(f);
    if (id != null) await _submit(id);
  }

  Future<void> _retryUpload() async {
    final id = await _upload.retry();
    if (id != null) await _submit(id);
  }

  Future<void> _submit(String fileId) async {
    if (!mounted) return;
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    setState(() {
      _submitting = true;
      _error = null;
      _pendingFileId = fileId;
    });
    try {
      final mine = await ref.read(assignmentsRepositoryProvider).submit(widget.assignment.id, fileId);
      if (!mounted) return;
      setState(() {
        _mine = mine;
        _pendingFileId = null;
      });
      _upload.reset();
      messenger.showSnackBar(SnackBar(content: Text(l10n.hwSubmitDone)));
      ref.invalidate(assignmentsProvider(widget.courseId));
    } on Object catch (e) {
      if (!mounted) return;
      final code = e is AppError ? e.code : null;
      setState(() {
        _error = e;
        if (code == 'hw.errPastDue') {
          _pastDue = true;
          _pendingFileId = null;
        }
        if (code == 'hw.errFileInvalid') _pendingFileId = null;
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
    return Scaffold(
      appBar: AppBar(title: Text(l10n.tabAssignments)),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Brief(assignment: a),
                const Divider(height: 32),
                Text(l10n.hwMySubmission, style: theme.textTheme.titleMedium),
                const SizedBox(height: 8),
                if (mine == null)
                  Text(open ? l10n.hwNotSubmitted : l10n.hwMissed, key: const ValueKey('hw-my-state'))
                else
                  Card(
                    key: const ValueKey('hw-my-submission'),
                    margin: EdgeInsets.zero,
                    child: ListTile(
                      leading: Icon(Icons.assignment_turned_in_outlined, color: theme.colorScheme.primary),
                      title: Text(l10n.hwSubmitted),
                      subtitle: Text(
                        mine.submittedAt == null
                            ? l10n.hwVersion(mine.version)
                            : l10n.hwSubmittedAt(dateTime(mine.submittedAt!), mine.version),
                      ),
                      trailing: IconButton(
                        key: const ValueKey('hw-my-download'),
                        tooltip: l10n.uploadDownload,
                        onPressed: () => downloadFile(context, ref, fileId: mine.fileId, name: '${a.title}-v${mine.version}'),
                        icon: const Icon(Icons.download),
                      ),
                    ),
                  ),
                const SizedBox(height: 16),
                if (!open)
                  Container(
                    key: const ValueKey('hw-past-due'),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: theme.colorScheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(8)),
                    child: Row(
                      children: [
                        const Icon(Icons.lock_clock_outlined),
                        const SizedBox(width: 12),
                        Expanded(child: Text(l10n.hwPastDue)),
                      ],
                    ),
                  )
                else ...[
                  UploadTile(controller: _upload, onRetry: _retryUpload),
                  const SizedBox(height: 8),
                  ListenableBuilder(
                    listenable: _upload,
                    builder: (context, _) {
                      final busy = _upload.busy || _submitting;
                      return Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          FilledButton.icon(
                            key: const ValueKey('hw-upload'),
                            onPressed: busy ? null : _pickAndUpload,
                            icon: const Icon(Icons.upload_file),
                            label: Text(mine == null ? l10n.hwUpload : l10n.hwReupload),
                          ),
                          if (_pendingFileId != null && !busy)
                            OutlinedButton.icon(
                              key: const ValueKey('hw-submit-retry'),
                              onPressed: () => _submit(_pendingFileId!),
                              icon: const Icon(Icons.refresh),
                              label: Text(l10n.hwSubmitRetry),
                            ),
                          if (_submitting) const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 8),
                  Text(
                    [
                      l10n.uploadMaxSize(formatBytes(ref.watch(uploadPolicyProvider).homeworkMaxBytes)),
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
