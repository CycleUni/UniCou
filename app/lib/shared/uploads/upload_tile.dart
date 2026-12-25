import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:material_ui/material_ui.dart';

import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/platform/desktop_shell.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../ui/ui.dart';
import 'file_source.dart';
import 'upload_controller.dart';
import 'upload_policy.dart';

/// Message for an upload failure: a front-end rejection, a field of `common.errValidation`, or a code.
String describeUploadError(BuildContext context, Object error, {UploadPurpose? purpose}) {
  final l10n = AppLocalizations.of(context);
  // The size of one picture is checked before asking, so here it is the room for all of them (SDD §22.95).
  if (purpose == UploadPurpose.setMedia && error is AppError && error.code == 'common.errPayloadTooLarge') {
    return error.extra['max_bytes'] == 0 ? l10n.qsetPicturesBusy : l10n.qsetPicturesFull;
  }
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
  final shell = ref.read(desktopShellProvider);
  final toast = UToaster.of(context);
  var paste = false;
  final source = await showUSheet<PickSource>(
    context: context,
    builder: (context) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          URow(
            key: const ValueKey('pick-gallery'),
            leading: const Icon(AppIcons.images),
            title: Text(l10n.uploadPickPhoto),
            onTap: () => Navigator.of(context).pop(PickSource.gallery),
          ),
          if (cameraAvailable)
            URow(
              key: const ValueKey('pick-camera'),
              leading: const Icon(AppIcons.camera),
              title: Text(l10n.uploadTakePhoto),
              onTap: () => Navigator.of(context).pop(PickSource.camera),
            ),
          URow(
            key: const ValueKey('pick-file'),
            leading: const Icon(AppIcons.folderOpen),
            title: Text(l10n.uploadPickFile),
            onTap: () => Navigator.of(context).pop(PickSource.file),
          ),
          if (shell != null)
            URow(
              key: const ValueKey('pick-clipboard'),
              leading: const Icon(AppIcons.clipboardPaste),
              title: Text(l10n.uploadPasteImage),
              onTap: () {
                paste = true;
                Navigator.of(context).pop();
              },
            ),
        ],
      ),
    ),
  );
  if (paste) {
    final png = await shell!.clipboardImage();
    if (png == null) {
      toast.show(l10n.uploadPasteNone);
      return null;
    }
    return PickedFile(
      file: XFile.fromData(png, mimeType: 'image/png'),
      name: 'clipboard.png',
      size: png.length,
    );
  }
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
          UploadPhase.preparing => (AppIcons.fileUp, null, l10n.uploadPreparing),
          UploadPhase.uploading => (AppIcons.fileUp, null, l10n.uploadProgress(pct)),
          UploadPhase.done => (AppIcons.circleCheck, theme.colorScheme.primary, l10n.uploadDone),
          UploadPhase.failed => (AppIcons.circleAlert, theme.colorScheme.error, describeUploadError(context, c.error!, purpose: c.purpose)),
          UploadPhase.cancelled => (AppIcons.circleX, theme.colorScheme.outline, l10n.uploadCancelled),
          UploadPhase.idle => (AppIcons.file, null, ''),
        };
        return UCard(
          key: const ValueKey('upload-tile'),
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
                            style: theme.textTheme.bodyMedium?.copyWith(color: c.phase == UploadPhase.failed ? color : null),
                          ),
                        ],
                      ),
                    ),
                    if (c.busy)
                      UIconButton(key: const ValueKey('upload-cancel'), tooltip: l10n.uploadCancel, onPressed: c.cancel, icon: AppIcons.x),
                    if (c.canRetry)
                      UIconButton(
                        key: const ValueKey('upload-retry'),
                        tooltip: l10n.retry,
                        onPressed: onRetry ?? c.retry,
                        icon: AppIcons.refreshCw,
                      ),
                    if (onRemove != null && !c.busy)
                      UIconButton(
                        key: const ValueKey('upload-remove'),
                        tooltip: l10n.uploadRemove,
                        onPressed: onRemove,
                        icon: AppIcons.trash2,
                      ),
                  ],
                ),
                if (c.busy) ...[
                  const SizedBox(height: 8),
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: UProgressBar(key: const ValueKey('upload-progress'), value: c.progress),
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
