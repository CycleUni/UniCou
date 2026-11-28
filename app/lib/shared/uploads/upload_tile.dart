import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../l10n/gen/app_localizations.dart';
import 'file_source.dart';
import 'upload_controller.dart';
import 'upload_policy.dart';

/// Message for an upload failure: a front-end rejection, a field of `common.errValidation`, or a code.
String describeUploadError(BuildContext context, Object error) {
  final l10n = AppLocalizations.of(context);
  if (error is UploadRejected) {
    return switch (error.reason) {
      RejectReason.empty => l10n.uploadEmpty,
      RejectReason.tooLarge => l10n.uploadTooLarge(formatBytes(error.maxBytes ?? 0)),
      RejectReason.typeNotAllowed => l10n.err_upload_errTypeNotAllowed,
    };
  }
  if (error is AppError && error.code == 'common.errValidation' && error.fields.isNotEmpty) {
    return ErrorCodeMapper.field(l10n, error.fields.values.first);
  }
  return ErrorCodeMapper.describe(context, error);
}

/// Asks where to pick from (photos only offer the library / camera besides files) and opens the picker.
Future<PickedFile?> pickUploadFile(BuildContext context, WidgetRef ref, {bool imagesOnly = false}) async {
  final pick = ref.read(filePickerFnProvider);
  if (!imagesOnly) return pick(PickSource.file);
  final l10n = AppLocalizations.of(context);
  final source = await showModalBottomSheet<PickSource>(
    context: context,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            key: const ValueKey('pick-gallery'),
            leading: const Icon(Icons.photo_library_outlined),
            title: Text(l10n.uploadPickPhoto),
            onTap: () => Navigator.of(context).pop(PickSource.gallery),
          ),
          if (cameraAvailable)
            ListTile(
              key: const ValueKey('pick-camera'),
              leading: const Icon(Icons.photo_camera_outlined),
              title: Text(l10n.uploadTakePhoto),
              onTap: () => Navigator.of(context).pop(PickSource.camera),
            ),
          ListTile(
            key: const ValueKey('pick-file'),
            leading: const Icon(Icons.folder_open_outlined),
            title: Text(l10n.uploadPickFile),
            onTap: () => Navigator.of(context).pop(PickSource.file),
          ),
        ],
      ),
    ),
  );
  return source == null ? null : pick(source, imagesOnly: true);
}

/// Progress, cancel, retry and the outcome of one [UploadController] (C-SYS-04).
class UploadTile extends StatelessWidget {
  const UploadTile({super.key, required this.controller, this.onRemove, this.onRetry});

  final UploadController controller;

  /// Replaces the plain [UploadController.retry] when the caller has a follow-up step (e.g. attach the file).
  final VoidCallback? onRetry;

  /// Shows a remove button (e.g. an attachment list) when given.
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final c = controller;
        final f = c.file;
        if (f == null) return const SizedBox.shrink();
        final pct = ((c.progress ?? 0) * 100).round();
        final (IconData icon, Color? color, String status) = switch (c.phase) {
          UploadPhase.preparing => (Icons.upload_file, null, l10n.uploadPreparing),
          UploadPhase.uploading => (Icons.upload_file, null, l10n.uploadProgress(pct)),
          UploadPhase.done => (Icons.check_circle, theme.colorScheme.primary, l10n.uploadDone),
          UploadPhase.failed => (Icons.error_outline, theme.colorScheme.error, describeUploadError(context, c.error!)),
          UploadPhase.cancelled => (Icons.cancel_outlined, theme.colorScheme.outline, l10n.uploadCancelled),
          UploadPhase.idle => (Icons.insert_drive_file_outlined, null, ''),
        };
        return Card(
          key: const ValueKey('upload-tile'),
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(icon, color: color),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(f.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyLarge),
                          Text(
                            '${formatBytes(f.size)} · $status',
                            key: const ValueKey('upload-status'),
                            style: theme.textTheme.bodySmall?.copyWith(color: c.phase == UploadPhase.failed ? color : null),
                          ),
                        ],
                      ),
                    ),
                    if (c.busy)
                      IconButton(
                        key: const ValueKey('upload-cancel'),
                        tooltip: l10n.uploadCancel,
                        onPressed: c.cancel,
                        icon: const Icon(Icons.close),
                      ),
                    if (c.canRetry)
                      IconButton(
                        key: const ValueKey('upload-retry'),
                        tooltip: l10n.retry,
                        onPressed: onRetry ?? c.retry,
                        icon: const Icon(Icons.refresh),
                      ),
                    if (onRemove != null && !c.busy)
                      IconButton(
                        key: const ValueKey('upload-remove'),
                        tooltip: l10n.uploadRemove,
                        onPressed: onRemove,
                        icon: const Icon(Icons.delete_outline),
                      ),
                  ],
                ),
                if (c.busy) ...[
                  const SizedBox(height: 8),
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: LinearProgressIndicator(key: const ValueKey('upload-progress'), value: c.progress),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}
