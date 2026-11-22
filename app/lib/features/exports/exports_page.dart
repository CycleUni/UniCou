import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/network/api_client.dart';
import '../../core/platform/file_saver.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/paging/paged.dart';
import '../../shared/widgets/empty_view.dart';
import '../attendance/attendance_labels.dart' show dateTime;
import 'export_models.dart';
import 'exports_repository.dart';

/// How often the history is re-read while a job is queued or running (SDD §15: the client polls).
const exportPollInterval = Duration(seconds: 3);

/// Days a finished export stays downloadable (POLICY.EXPORT_RETENTION_DAYS).
const exportRetentionDays = 7;

String exportKindLabel(AppLocalizations l10n, String kind) => switch (kind) {
  'grade_summary' => l10n.exportKindGradeSummary,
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

/// T-GRD-05/06: request an export (kind × csv/xlsx), then poll the download history until it is ready and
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
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _history.addListener(_syncPolling);
    _history.loadMore();
  }

  @override
  void dispose() {
    _poll?.cancel();
    _history.dispose();
    super.dispose();
  }

  bool get _anyPending => _history.items.any((j) => j.isPending);

  void _syncPolling() {
    if (_anyPending) {
      _poll ??= Timer.periodic(exportPollInterval, (_) => _refreshStatuses());
    } else {
      _poll?.cancel();
      _poll = null;
    }
  }

  /// No per-job endpoint: re-read the newest page and update the jobs it contains.
  Future<void> _refreshStatuses() async {
    try {
      final page = await ref.read(exportsRepositoryProvider).list(widget.courseId);
      if (!mounted) return;
      for (final j in page.items) {
        if (_history.items.any((x) => x.id == j.id)) _history.replaceWhere((x) => x.id == j.id, j);
      }
    } on Object {
      // Transient: the next tick tries again.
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

  Future<void> _create() async {
    final l10n = AppLocalizations.of(context);
    // One key per distinct request: a retry after a network failure is not a second job.
    final key = _idempotencyKey ??= const Uuid().v4();
    setState(() {
      _creating = true;
      _error = null;
    });
    try {
      final job = await ref.read(exportsRepositoryProvider).create(widget.courseId, kind: _kind, format: _format, idempotencyKey: key);
      if (!mounted) return;
      _idempotencyKey = null;
      if (!_history.items.any((j) => j.id == job.id)) {
        _history.items.insert(0, job);
      }
      // replaceWhere notifies listeners (the list and the poller).
      _history.replaceWhere((j) => j.id == job.id, job);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.exportCreated)));
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  Future<void> _download(ExportJob job) async {
    final l10n = AppLocalizations.of(context);
    setState(() => _downloading.add(job.id));
    try {
      final bytes = await ref.read(exportsRepositoryProvider).download(job.id);
      await ref.read(fileSaverProvider)(job.saveName, bytes, job.mimeType);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.exportDownloaded)));
    } on Object catch (e) {
      if (!mounted) return;
      if (e is AppError && e.code == 'export.errExpired') _history.replaceWhere((j) => j.id == job.id, job.withStatus('expired'));
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(ErrorCodeMapper.describe(context, e))));
    } finally {
      if (mounted) setState(() => _downloading.remove(job.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.exportTitle)),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Wrap(
              spacing: 16,
              runSpacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _Labeled(
                  label: l10n.exportKind,
                  child: SegmentedButton<String>(
                    key: const ValueKey('export-kind'),
                    segments: [for (final k in exportKinds) ButtonSegment(value: k, label: Text(exportKindLabel(l10n, k)))],
                    selected: {_kind},
                    onSelectionChanged: _creating ? null : (s) => _setKind(s.single),
                  ),
                ),
                _Labeled(
                  label: l10n.exportFormat,
                  child: SegmentedButton<String>(
                    key: const ValueKey('export-format'),
                    segments: [
                      ButtonSegment(value: 'csv', label: Text(l10n.exportFormatCsv)),
                      ButtonSegment(value: 'xlsx', label: Text(l10n.exportFormatXlsx)),
                    ],
                    selected: {_format},
                    onSelectionChanged: _creating ? null : (s) => _setFormat(s.single),
                  ),
                ),
                FilledButton.icon(
                  key: const ValueKey('export-create'),
                  onPressed: _creating ? null : _create,
                  icon: const Icon(Icons.file_download_outlined),
                  label: Text(_creating ? l10n.exportCreating : l10n.exportCreate),
                ),
              ],
            ),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: ErrorBanner(error: _error),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text(l10n.exportHistory, style: theme.textTheme.titleMedium),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 2, 16, 4),
            child: Text(l10n.exportRetention(exportRetentionDays), style: theme.textTheme.bodySmall),
          ),
          Expanded(
            child: Material(
              child: PagedListView<ExportJob>(
                controller: _history,
                padding: EdgeInsets.zero,
                empty: EmptyView(key: const ValueKey('exports-empty'), icon: Icons.history, message: l10n.exportEmpty),
                itemBuilder: (context, j) => _JobTile(job: j, downloading: _downloading.contains(j.id), onDownload: () => _download(j)),
              ),
            ),
          ),
        ],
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
      Text(label, style: Theme.of(context).textTheme.labelMedium),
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
    return ListTile(
      key: ValueKey('export-${job.id}'),
      leading: Icon(job.format == 'xlsx' ? Icons.grid_on : Icons.description_outlined),
      title: Text('${exportKindLabel(l10n, job.kind)} · ${job.format.toUpperCase()}'),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(details.join(' · ')),
          if (failed)
            Text(
              l10n.exportFailedReason(ErrorCodeMapper.message(l10n, job.errorCode ?? 'common.errInternal')),
              key: ValueKey('export-error-${job.id}'),
              style: TextStyle(color: theme.colorScheme.error),
            ),
        ],
      ),
      trailing: switch (status) {
        'done' => IconButton(
          key: ValueKey('download-${job.id}'),
          tooltip: l10n.exportDownload,
          onPressed: downloading ? null : onDownload,
          icon: const Icon(Icons.download),
        ),
        // Static icon, not a spinner: the poller updates the row.
        'queued' || 'running' => Icon(Icons.hourglass_top, key: ValueKey('export-pending-${job.id}'), color: theme.colorScheme.primary),
        'failed' => Icon(Icons.error_outline, color: theme.colorScheme.error),
        _ => Icon(Icons.timer_off_outlined, color: theme.colorScheme.outline),
      },
    );
  }
}
