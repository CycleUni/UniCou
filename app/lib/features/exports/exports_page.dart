import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/network/api_client.dart';
import '../../core/network/retry_policy.dart';
import '../../core/platform/file_saver.dart';
import '../../core/realtime/course_changed.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/paging/paged.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/action_bar.dart';
import '../../shared/widgets/empty_view.dart';
import '../../shared/widgets/page_column.dart';
import '../../shared/widgets/updates_stopped.dart';
import '../attendance/attendance_labels.dart' show dateTime;
import 'export_layout_dialog.dart';
import 'export_models.dart';
import 'exports_repository.dart';

/// The server tells the requester when a job finishes or fails (`course.changed` scope `exports`, docs/02-SDD.md 9.4.6), so nothing
/// polls any more. This is the one slow safety read while a job is pending, for a hint that was lost (a reconnect, a recycled object).
const exportSafetyPoll = Duration(seconds: 60);

/// After [exportMaxPolls] of them (about ten minutes) the page stops and shows a button.
const exportPollDelays = [exportSafetyPoll];
const exportMaxPolls = 10;

/// Days a finished export stays downloadable (POLICY.EXPORT_RETENTION_DAYS).
const exportRetentionDays = 7;

String exportKindLabel(AppLocalizations l10n, String kind) => switch (kind) {
  'grade_summary' => l10n.exportKindGradeSummary,
  'weighted_grades' => l10n.exportKindWeightedGrades,
  'attendance' => l10n.exportKindAttendance,
  'activity_result' => l10n.exportKindActivityResult,
  _ => kind,
};

String exportStatusLabel(AppLocalizations l10n, String status) => switch (status) {
  'queued' => l10n.exportStatusQueued,
  'running' => l10n.exportStatusRunning,
  'done' => l10n.exportStatusDone,
  'failed' => l10n.exportStatusFailed,
  'expired' => l10n.exportStatusExpired,
  _ => status,
};

/// T-GRD-05/06: request an export (kind × csv/xlsx), then wait for the server's hint (one slow safety read) until it is ready and
/// download it (a browser download on Web, a save dialog on native — the shared [fileSaverProvider]).
class ExportsPage extends ConsumerStatefulWidget {
  const ExportsPage({super.key, required this.courseId});
  final String courseId;

  @override
  ConsumerState<ExportsPage> createState() => _ExportsPageState();
}

class _ExportsPageState extends ConsumerState<ExportsPage> {
  late final _history = PagedController<ExportJob>((cursor) => ref.read(exportsRepositoryProvider).list(widget.courseId, cursor: cursor));
  String _kind = exportKinds.first;
  String _format = exportFormats.first;
  bool _creating = false;
  Object? _error;
  String? _idempotencyKey;
  final _downloading = <String>{};

  /// Jobs created on this page visit (D24): only these download automatically when they finish, so
  /// opening the history never triggers downloads for jobs started elsewhere or on an earlier visit.
  final _autoEligible = <String>{};
  final _autoStarted = <String>{};

  /// Serialises automatic downloads so two jobs finishing together do not open two save dialogs at once.
  Future<void> _autoChain = Future<void>.value();
  late final _poll = PollLoop(
    delays: exportPollDelays,
    maxPolls: exportMaxPolls,
    poll: _refreshStatuses,
    onStopped: () => mounted ? setState(() {}) : null,
  );

  @override
  void initState() {
    super.initState();
    _history.addListener(_syncPolling);
    _history.loadMore();
  }

  @override
  void dispose() {
    _poll.stop();
    _history.dispose();
    super.dispose();
  }

  bool get _anyPending => _history.items.any((j) => j.isPending);

  void _syncPolling() {
    if (_anyPending) {
      _poll.start();
    } else {
      _poll.stop();
    }
  }

  /// No per-job endpoint: re-read the newest page and update the jobs it contains.
  Future<void> _refreshStatuses() async {
    final page = await ref.read(exportsRepositoryProvider).list(widget.courseId);
    if (!mounted) return;
    for (final j in page.items) {
      ExportJob? old;
      for (final x in _history.items) {
        if (x.id == j.id) old = x;
      }
      if (old == null) continue;
      _history.replaceWhere((x) => x.id == j.id, j);
      if (old.isPending && !j.isPending && _autoEligible.contains(j.id)) _onJobFinished(j);
    }
  }

  /// A job created here has finished (D24): download it without another tap, or report the failure.
  /// The manual download button stays available either way.
  void _onJobFinished(ExportJob job) {
    if (job.status == 'done' && job.canDownload(DateTime.now().millisecondsSinceEpoch)) {
      if (!_autoStarted.add(job.id)) return;
      _autoChain = _autoChain.then((_) => _download(job, auto: true));
    } else if (job.status == 'failed') {
      final l10n = AppLocalizations.of(context);
      final code = job.errorCode ?? 'common.errInternal';
      UToaster.of(context).showError(l10n, AppError(code: code), message: l10n.exportFailedReason(ErrorCodeMapper.message(l10n, code)));
    }
  }

  void _setKind(String k) => setState(() {
    _kind = k;
    _idempotencyKey = null;
  });

  void _setFormat(String f) => setState(() {
    _format = f;
    _idempotencyKey = null;
  });

  Future<void> _createWithLayout() async {
    final layout = await showExportLayoutDialog(context, courseId: widget.courseId, kind: _kind);
    if (layout == null || !mounted) return;
    await _create(layout);
  }

  Future<void> _create([ExportLayout? layout]) async {
    final l10n = AppLocalizations.of(context);
    final toast = UToaster.of(context);
    // One key per distinct request: a retry after a network failure is not a second job.
    final key = layout == null ? _idempotencyKey ??= const Uuid().v4() : const Uuid().v4();
    setState(() {
      _creating = true;
      _error = null;
    });
    try {
      final job = await ref
          .read(exportsRepositoryProvider)
          .create(widget.courseId, kind: _kind, format: _format, idempotencyKey: key, layout: layout);
      if (!mounted) return;
      _idempotencyKey = null;
      if (!_history.items.any((j) => j.id == job.id)) {
        _history.items.insert(0, job);
      }
      // replaceWhere notifies listeners (the list and the poller).
      _history.replaceWhere((j) => j.id == job.id, job);
      _autoEligible.add(job.id);
      // A new job after the reads had stopped: they start over.
      if (_poll.stopped && job.isPending) _poll.retry();
      if (job.isPending) {
        toast.showSuccess(l10n.exportCreated);
      } else {
        // Already finished when created: download now instead of waiting for a poll transition.
        _onJobFinished(job);
      }
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  /// Downloads [job] through the shared file saver (a browser download on Web, a save dialog on
  /// native). [auto] marks the D24 automatic download: its success toast names the completed export,
  /// and a failure offers a retry in the error toast while the manual button remains in the list.
  Future<void> _download(ExportJob job, {bool auto = false}) async {
    if (!mounted || _downloading.contains(job.id)) return;
    final l10n = AppLocalizations.of(context);
    final toast = UToaster.of(context);
    final save = ref.read(fileSaverProvider);
    final repo = ref.read(exportsRepositoryProvider);
    setState(() => _downloading.add(job.id));
    try {
      await _saveJob(job, auto: auto, l10n: l10n, toast: toast, save: save, repo: repo);
    } finally {
      if (mounted) setState(() => _downloading.remove(job.id));
    }
  }

  /// The download itself, on dependencies captured before any `await`, so the error toast's retry
  /// still works after the user leaves this page. The expired-row update needs the page and is skipped then.
  Future<void> _saveJob(
    ExportJob job, {
    required bool auto,
    required AppLocalizations l10n,
    required UToaster toast,
    required FileSaver save,
    required ExportsRepository repo,
  }) async {
    try {
      final bytes = await repo.download(job.id);
      await save(job.saveName, bytes, job.mimeType);
      toast.showSuccess(auto ? l10n.exportReadyDownloaded : l10n.exportDownloaded);
    } on Object catch (e) {
      final expired = e is AppError && e.code == 'export.errExpired';
      if (expired && mounted) _history.replaceWhere((j) => j.id == job.id, job.withStatus('expired'));
      toast.showError(
        l10n,
        e,
        message: expired ? null : l10n.exportDownloadFailed,
        actionLabel: expired ? null : l10n.retry,
        onAction: expired ? null : () => _saveJob(job, auto: auto, l10n: l10n, toast: toast, save: save, repo: repo).ignore(),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    // My job finished or failed: re-read the history once (only while one is pending; the hint comes to the requester only).
    listenCourseChanged(ref, widget.courseId, 'exports', () {
      if (_anyPending) _refreshStatuses();
    }, active: () => mounted);
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return UPage(
      title: Text(l10n.exportTitle),
      body: UHeadBody(
        head: PageColumn(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: Wrap(
                  spacing: 16,
                  runSpacing: 16,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _Labeled(
                      label: l10n.exportKind,
                      child: USegmented<String>(
                        key: const ValueKey('export-kind'),
                        segments: [for (final k in exportKinds) USegment(value: k, label: exportKindLabel(l10n, k))],
                        selected: _kind,
                        onChanged: _creating ? null : _setKind,
                      ),
                    ),
                    _Labeled(
                      label: l10n.exportFormat,
                      child: USegmented<String>(
                        key: const ValueKey('export-format'),
                        segments: [
                          USegment(value: 'csv', label: l10n.exportFormatCsv),
                          USegment(value: 'xlsx', label: l10n.exportFormatXlsx),
                        ],
                        selected: _format,
                        onChanged: _creating ? null : _setFormat,
                      ),
                    ),
                  ],
                ),
              ),
              ActionBar.of(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                primary: UButton(
                  key: const ValueKey('export-create'),
                  onPressed: _creating ? null : () => _create(),
                  icon: AppIcons.download,
                  label: Text(_creating ? l10n.exportCreating : l10n.exportCreate),
                ),
                actions: [
                  if (layoutKinds.contains(_kind))
                    PageAction(
                      key: const ValueKey('export-layout'),
                      onPressed: _creating ? null : _createWithLayout,
                      icon: AppIcons.table,
                      label: l10n.layoutTitle,
                    ),
                  PageAction(
                    key: const ValueKey('export-gradebook'),
                    onPressed: () => context.push('/courses/${widget.courseId}/stats/gradebook'),
                    icon: AppIcons.fileUp,
                    label: l10n.gbTitle,
                  ),
                ],
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: ErrorBanner(error: _error),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 24, 16, 0),
                child: Text(l10n.exportHistory, style: theme.textTheme.titleMedium),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Text(l10n.exportRetention(exportRetentionDays), style: theme.textTheme.bodyMedium),
              ),
              if (_poll.stopped)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: UpdatesStopped(
                    onRetry: () {
                      _poll.retry();
                      setState(() {});
                    },
                  ),
                ),
            ],
          ),
        ),
        body: ColoredBox(
          color: context.appColors.paper,
          child: PageColumn(
            child: PagedListView<ExportJob>(
              controller: _history,
              ruled: true,
              padding: EdgeInsets.zero,
              // D22: the first export is created from the empty state, with the kind/format chosen above.
              empty: EmptyView(
                key: const ValueKey('exports-empty'),
                icon: AppIcons.history,
                message: l10n.exportEmpty,
                action: UButton(
                  key: const ValueKey('exports-empty-create'),
                  onPressed: _creating ? null : () => _create(),
                  icon: AppIcons.download,
                  label: Text(_creating ? l10n.exportCreating : l10n.exportCreate),
                ),
              ),
              itemBuilder: (context, j) => _JobTile(job: j, downloading: _downloading.contains(j.id), onDownload: () => _download(j)),
            ),
          ),
        ),
      ),
    );
  }
}

class _Labeled extends StatelessWidget {
  const _Labeled({required this.label, required this.child});
  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      // Chrome label above a control: never selectable, never I-beam.
      SelectionContainer.disabled(child: Text(label, style: Theme.of(context).textTheme.labelMedium)),
      const SizedBox(height: 4),
      child,
    ],
  );
}

class _JobTile extends StatelessWidget {
  const _JobTile({required this.job, required this.downloading, required this.onDownload});
  final ExportJob job;
  final bool downloading;
  final VoidCallback onDownload;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final now = DateTime.now().millisecondsSinceEpoch;
    final expired = job.isExpired(now);
    final status = expired ? 'expired' : job.status;
    final failed = status == 'failed';
    final details = [
      dateTime(job.createdAt),
      exportStatusLabel(l10n, status),
      if (status == 'done' && job.rowCount != null) l10n.exportRows(job.rowCount!),
      if (status == 'done' && job.expiresAt != null) l10n.exportExpiresAt(dateTime(job.expiresAt!)),
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: UListRow(
        key: ValueKey('export-${job.id}'),
        threeLine: true,
        leading: Icon(job.format == 'xlsx' ? AppIcons.grid3x3 : AppIcons.fileText),
        title: Text('${exportKindLabel(l10n, job.kind)} · ${job.format.toUpperCase()}'),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(details.join(' · ')),
            if (job.unencodable.isNotEmpty)
              Text(l10n.layoutUnencodable(job.unencodable.join(' ')), key: ValueKey('export-unencodable-${job.id}')),
            if (failed)
              Text(
                l10n.exportFailedReason(ErrorCodeMapper.message(l10n, job.errorCode ?? 'common.errInternal')),
                key: ValueKey('export-error-${job.id}'),
                style: TextStyle(color: theme.colorScheme.error),
              ),
          ],
        ),
        trailing: switch (status) {
          'done' => UIconButton(
            key: ValueKey('download-${job.id}'),
            tooltip: l10n.exportDownload,
            onPressed: downloading ? null : onDownload,
            icon: AppIcons.download,
          ),
          // Static icon, not a spinner: the poller updates the row.
          'queued' || 'running' => Icon(AppIcons.hourglass, key: ValueKey('export-pending-${job.id}'), color: theme.colorScheme.primary),
          'failed' => Icon(AppIcons.circleAlert, color: theme.colorScheme.error),
          _ => Icon(AppIcons.timerOff, color: theme.colorScheme.outline),
        },
      ),
    );
  }
}
