import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../../shared/uploads/upload_controller.dart';
import '../../shared/uploads/upload_policy.dart';
import '../../shared/uploads/upload_repository.dart';
import '../../shared/uploads/upload_tile.dart';
import 'media_image.dart';

/// One image through the two-step upload (SDD §13.1): question / option media in the editor (T-QST-10)
/// or a student's image answer (S-LIVE-07), and the pictures of a personal question set. [fileId] is the committed file; [onChanged] reports a new
/// one (or null when removed). Keys: `$keyPrefix-pick`, `$keyPrefix-remove`.
class ImageUploadField extends ConsumerStatefulWidget {
  const ImageUploadField({
    super.key,
    this.courseId,
    required this.purpose,
    required this.fileId,
    required this.onChanged,
    required this.keyPrefix,
    this.enabled = true,
    this.compact = false,
    this.label,
    this.onUploading,
  });

  /// Null for a picture that belongs to no course (a personal question set).
  final String? courseId;
  final UploadPurpose purpose;
  final String? fileId;
  final ValueChanged<String?> onChanged;
  final String keyPrefix;
  final bool enabled;

  /// Icon button and a small thumbnail (option rows).
  final bool compact;
  final String? label;

  /// Whether a picked picture is not up yet (on its way, or failed and still there to be tried again).
  final ValueChanged<bool>? onUploading;

  @override
  ConsumerState<ImageUploadField> createState() => _ImageUploadFieldState();
}

class _ImageUploadFieldState extends ConsumerState<ImageUploadField> {
  late final UploadController _upload = UploadController(
    repository: ref.read(uploadRepositoryProvider),
    policy: ref.read(uploadPolicyProvider),
    purpose: widget.purpose,
    courseId: widget.courseId,
  )..addListener(_changed);

  bool _uploading = false;

  void _changed() {
    if (!mounted) return;
    setState(() {});
    final uploading = _upload.file != null;
    if (uploading == _uploading) return;
    _uploading = uploading;
    widget.onUploading?.call(uploading);
  }

  @override
  void dispose() {
    _upload
      ..removeListener(_changed)
      ..dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final f = await pickUploadFile(context, ref, imagesOnly: true);
    if (f == null || !mounted) return;
    final id = await _upload.start(f);
    if (id != null && mounted) {
      widget.onChanged(id);
      _upload.reset();
    }
  }

  Future<void> _retry() async {
    final id = await _upload.retry();
    if (id != null && mounted) {
      widget.onChanged(id);
      _upload.reset();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final fid = widget.fileId;
    final p = widget.keyPrefix;
    if (_upload.file != null) {
      final tile = UploadTile(controller: _upload, onRetry: _retry, onRemove: _upload.reset);
      return widget.compact ? SizedBox(width: 220, child: tile) : tile;
    }
    if (fid != null) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: MediaImage(fileId: fid, height: widget.compact ? 40 : 120, label: widget.label),
          ),
          UIconButton(
            key: ValueKey('$p-remove'),
            tooltip: l10n.actRemoveImage,
            onPressed: widget.enabled ? () => widget.onChanged(null) : null,
            icon: AppIcons.x,
          ),
        ],
      );
    }
    if (widget.compact) {
      return UIconButton(
        key: ValueKey('$p-pick'),
        tooltip: widget.label ?? l10n.actAddImage,
        onPressed: widget.enabled ? _pick : null,
        icon: AppIcons.imagePlus,
      );
    }
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: UButton.secondary(
        key: ValueKey('$p-pick'),
        onPressed: widget.enabled ? _pick : null,
        icon: AppIcons.imagePlus,
        label: Text(widget.label ?? l10n.actAddImage),
      ),
    );
  }
}
