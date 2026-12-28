import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/network/api_client.dart';
import '../../core/network/retry_policy.dart';
import '../../core/platform/file_saver.dart';
import '../../core/realtime/course_changed.dart';
import '../../core/time/course_zone.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_card.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../../shared/widgets/updates_stopped.dart';
import '../activities/activities_repository.dart';
import '../activities/activity_models.dart';
import '../courses/courses_repository.dart' show courseZoneProvider;
import '../exam/exam_windows.dart';
import '../exports/export_models.dart';
import '../exports/exports_page.dart' show exportMaxPolls, exportPollDelays, exportStatusLabel;
import '../exports/exports_repository.dart';

/// T-LIVE-13 reset: asks, then `closed` → `ready` with a new run (earlier runs stay in the review).
/// Returns the reset activity, or null when canceled / failed (the error is shown in a snackbar).
Future<Activity?> confirmResetActivity(BuildContext context, WidgetRef ref, String activityId, {String? courseId}) async {
  final l10n = AppLocalizations.of(context);
  final zone = courseId == null ? CourseZone.of(null) : ref.read(courseZoneProvider(courseId));
  final ok = await confirm(context, title: l10n.liveReset, message: l10n.liveResetConfirm, confirmLabel: l10n.liveReset, destructive: true);
  if (!ok || !context.mounted) return null;
  final toast = UToaster.of(context);
  final repo = ref.read(activitiesRepositoryProvider);
  try {
    Activity a;
    try {
      a = await repo.reset(activityId);
    } on Object catch (e) {
      // T-EXAM-14: an exam with extensions or make-ups still to come asks again, naming them.
      if (!isWindowsPending(e) || !context.mounted) rethrow;
      if (!await _confirmResetWindows(context, ref, activityId, e, zone: zone, courseId: courseId)) return null;
      a = await repo.reset(activityId, confirmWindows: true);
    }
    if (context.mounted) toast.showSuccess(l10n.liveResetDone);
    return a;
  } on Object catch (e) {
    if (context.mounted) toast.showError(l10n, e);
    return null;
  }
}

Future<bool> _confirmResetWindows(
  BuildContext context,
  WidgetRef ref,
  String activityId,
  Object error, {
  required CourseZone zone,
  String? courseId,
}) async {
  final l10n = AppLocalizations.of(context);
  final e = ApiClient.errorOf(error);
  final ids = [for (final u in (e.extra['user_ids'] is List ? e.extra['user_ids'] as List<dynamic> : const <Object>[])) '$u'];
  final names = await examWindowNamesOf(ref, activityId, ids, courseId: courseId);
  if (!context.mounted) return false;
  return await showUDialog<bool>(
        context: context,
        builder: (context) => UDialog(
          key: const ValueKey('reset-windows-dialog'),
          title: Text(l10n.examResetWindowsTitle),
          content: ExamWindowNames(
            message: l10n.examResetWindows,
            names: names,
            latestEndAt: (e.extra['latest_end_at'] as num?)?.toInt(),
            zone: zone,
          ),
          actions: [
            UButton.quiet(onPressed: () => Navigator.of(context).pop(false), label: Text(l10n.cancel)),
            UButton.danger(
              key: const ValueKey('reset-windows-confirm'),
              onPressed: () => Navigator.of(context).pop(true),
              label: Text(l10n.liveReset),
            ),
          ],
        ),
      ) ??
      false;
}

/// T-LIVE-12: export one activity's results (csv / xlsx), wait for the job and save the file.
/// [start] queues another kind of activity export (exam scores, M5-F04) instead of `activity_result`;
/// [title] names it.
Future<void> showActivityExport(
  BuildContext context, {
  required String courseId,
  required String activityId,
  Future<ExportJob> Function(String format)? start,
  String? title,
}) => showUDialog<void>(
  context: context,
  builder: (context) => ActivityExportDialog(courseId: courseId, activityId: activityId, start: start, title: title),
);

class ActivityExportDialog extends ConsumerStatefulWidget {
  const ActivityExportDialog({super.key, required this.courseId, required this.activityId, this.start, this.title});
  final String courseId;
  final String activityId;
  final Future<ExportJob> Function(String format)? start;
  final String? title;

  @override
  ConsumerState<ActivityExportDialog> createState() => _ActivityExportDialogState();
}

class _ActivityExportDialogState extends ConsumerState<ActivityExportDialog> {
  String _format = 'csv';
  ExportJob? _job;
  bool _busy = false;
  bool _autoStarted = false;
  Object? _error;
  late final _poll = PollLoop(
    delays: exportPollDelays,
    maxPolls: exportMaxPolls,
    poll: _refresh,
    onStopped: () => mounted ? setState(() {}) : null,
  );

  @override
  void dispose() {
    _poll.stop();
    super.dispose();
  }

  Future<void> _start() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final job = await (widget.start?.call(_format) ?? ref.read(activitiesRepositoryProvider).export(widget.activityId, format: _format));
      if (!mounted) return;
      setState(() => _job = job);
      if (job.isPending) {
        _poll.start();
      } else if (job.status == 'done') {
        _autoDownload();
      }
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// No per-job endpoint: the course's newest exports include this one.
  Future<void> _refresh() async {
    final id = _job?.id;
    if (id == null) return;
    final page = await ref.read(exportsRepositoryProvider).list(widget.courseId);
    if (!mounted) return;
    for (final j in page.items) {
      if (j.id == id) {
        final wasPending = _job?.isPending ?? false;
        setState(() => _job = j);
        if (!j.isPending) _poll.stop();
        // D24: a finished export downloads without another tap; the manual button stays as retry.
        if (wasPending && j.status == 'done') _autoDownload();
      }
    }
  }

  void _autoDownload() {
    if (_autoStarted || _busy) return;
    _autoStarted = true;
    _download(auto: true).ignore();
  }

  /// Downloads the finished job through the shared file saver (a browser download on Web, a save
  /// dialog on native). On success the dialog closes and a success toast confirms the download; on
  /// failure the dialog stays open with the error and the manual download button as the retry.
  Future<void> _download({bool auto = false}) async {
    final job = _job!;
    final l10n = AppLocalizations.of(context);
    final toast = UToaster.of(context);
    final save = ref.read(fileSaverProvider);
    final repo = ref.read(exportsRepositoryProvider);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final bytes = await repo.download(job.id);
      await save(job.saveName, bytes, job.mimeType);
      if (mounted) Navigator.of(context).pop();
      toast.showSuccess(auto ? l10n.exportReadyDownloaded : l10n.exportDownloaded);
    } on Object catch (e) {
      if (mounted) {
        setState(() => _error = e);
      } else {
        // The dialog closed during the download: report on the root overlay, with a working retry
        // on the dependencies captured above.
        toast.showError(
          l10n,
          e,
          message: l10n.exportDownloadFailed,
          actionLabel: l10n.retry,
          onAction: () => _retryDownload(job, l10n: l10n, toast: toast, save: save, repo: repo).ignore(),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _retryDownload(
    ExportJob job, {
    required AppLocalizations l10n,
    required UToaster toast,
    required FileSaver save,
    required ExportsRepository repo,
  }) async {
    try {
      final bytes = await repo.download(job.id);
      await save(job.saveName, bytes, job.mimeType);
      toast.showSuccess(l10n.exportReadyDownloaded);
    } on Object catch (e) {
      toast.showError(
        l10n,
        e,
        message: l10n.exportDownloadFailed,
        actionLabel: l10n.retry,
        onAction: () => _retryDownload(job, l10n: l10n, toast: toast, save: save, repo: repo).ignore(),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    // The export finished (the server tells its requester): read once; the slow timer is only the safety net for a lost hint.
    listenCourseChanged(ref, widget.courseId, 'exports', () {
      if (_job?.isPending ?? false) _refresh();
    }, active: () => mounted);
    final l10n = AppLocalizations.of(context);
    final job = _job;
    final ready = job != null && job.status == 'done';
    return UDialog(
      title: Text(widget.title ?? l10n.liveExport),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          USegmented<String>(
            key: const ValueKey('export-format'),
            expand: true,
            segments: [for (final f in exportFormats) USegment(value: f, label: f.toUpperCase())],
            selected: _format,
            onChanged: job != null || _busy ? null : (f) => setState(() => _format = f),
          ),
          if (job != null) ...[
            const SizedBox(height: 16),
            Row(
              children: [
                if (job.isPending && !_poll.stopped) ...[const USpinner(size: 18, strokeWidth: 2), const SizedBox(width: 12)],
                Expanded(child: Text(exportStatusLabel(l10n, job.status), key: const ValueKey('export-status'))),
              ],
            ),
            if (_poll.stopped)
              UpdatesStopped(
                onRetry: () {
                  _poll.retry();
                  setState(() {});
                },
              ),
            if (job.status == 'failed' && job.errorCode != null) Text(ErrorCodeMapper.message(l10n, job.errorCode!)),
          ],
          ErrorBanner(error: _error),
        ],
      ),
      actions: [
        UButton.quiet(onPressed: () => Navigator.of(context).pop(), label: Text(l10n.liveCloseDialog)),
        if (job == null)
          SubmitButton(key: const ValueKey('export-start'), label: widget.title ?? l10n.liveExport, busy: _busy, onPressed: _start)
        else if (ready)
          SubmitButton(
            key: const ValueKey('export-download'),
            label: l10n.liveExportDownload,
            busy: _busy,
            onPressed: () => _download().ignore(),
          ),
      ],
    );
  }
}
