import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/platform/file_saver.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/uploads/upload_controller.dart';
import '../../shared/uploads/upload_policy.dart';
import '../../shared/uploads/upload_repository.dart';
import '../../shared/uploads/upload_tile.dart';
import '../activities/media_image.dart';

bool _isPdf(Uint8List b) => b.length >= 4 && b[0] == 0x25 && b[1] == 0x50 && b[2] == 0x44 && b[3] == 0x46;

/// An item's explanation file (S-EXAM-02): an image is shown inline, a PDF offers a download.
class ExplanationView extends ConsumerWidget {
  const ExplanationView({super.key, required this.fileId, required this.saveName, this.height = 160});
  final String fileId;

  /// File name for the PDF download (without extension).
  final String saveName;
  final double height;

  Future<void> _save(BuildContext context, WidgetRef ref, Uint8List bytes) async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final name = '$saveName.pdf';
    try {
      await ref.read(fileSaverProvider)(name, bytes, pdfType);
      messenger.showSnackBar(SnackBar(content: Text(l10n.uploadSaved(name))));
    } on Object catch (e) {
      if (context.mounted) messenger.showSnackBar(SnackBar(content: Text(ErrorCodeMapper.describe(context, e))));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final bytes = ref.watch(mediaBytesProvider((fileId: fileId, url: null))).value;
    if (bytes != null && _isPdf(bytes)) {
      return OutlinedButton.icon(
        key: ValueKey('explanation-pdf-$fileId'),
        onPressed: () => _save(context, ref, bytes),
        icon: const Icon(Icons.picture_as_pdf_outlined),
        label: Text(l10n.examExplanationPdf),
      );
    }
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: MediaImage(key: ValueKey('explanation-image-$fileId'), fileId: fileId, height: height),
    );
  }
}

/// Editor field for an item's explanation (purpose `explanation`: image or PDF, SDD §13.2). [fileId] is
/// the committed file; [onChanged] reports a new one or null. Keys: `$keyPrefix-pick` / `-remove`.
class ExplanationField extends ConsumerStatefulWidget {
  const ExplanationField({
    super.key,
    required this.courseId,
    required this.fileId,
    required this.onChanged,
    required this.keyPrefix,
    this.enabled = true,
  });

  final String courseId;
  final String? fileId;
  final ValueChanged<String?> onChanged;
  final String keyPrefix;
  final bool enabled;

  @override
  ConsumerState<ExplanationField> createState() => _ExplanationFieldState();
}

class _ExplanationFieldState extends ConsumerState<ExplanationField> {
  late final UploadController _upload = UploadController(
    repository: ref.read(uploadRepositoryProvider),
    policy: ref.read(uploadPolicyProvider),
    purpose: UploadPurpose.explanation,
    courseId: widget.courseId,
  )..addListener(_changed);

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _upload
      ..removeListener(_changed)
      ..dispose();
    super.dispose();
  }

  Future<void> _done(Future<String?> run) async {
    final id = await run;
    if (id != null && mounted) {
      widget.onChanged(id);
      _upload.reset();
    }
  }

  Future<void> _pick() async {
    final f = await pickUploadFile(context, ref);
    if (f == null || !mounted) return;
    await _done(_upload.start(f));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final fid = widget.fileId;
    final p = widget.keyPrefix;
    if (_upload.file != null) {
      return UploadTile(controller: _upload, onRetry: () => _done(_upload.retry()), onRemove: _upload.reset);
    }
    if (fid != null) {
      return Row(
        children: [
          Text(l10n.examExplanation, style: Theme.of(context).textTheme.labelLarge),
          const SizedBox(width: 8),
          Flexible(
            child: ExplanationView(fileId: fid, saveName: 'explanation', height: 80),
          ),
          IconButton(
            key: ValueKey('$p-remove'),
            tooltip: l10n.examExplanationRemove,
            onPressed: widget.enabled ? () => widget.onChanged(null) : null,
            icon: const Icon(Icons.close),
          ),
        ],
      );
    }
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: OutlinedButton.icon(
        key: ValueKey('$p-pick'),
        onPressed: widget.enabled ? _pick : null,
        icon: const Icon(Icons.attach_file),
        label: Text(l10n.examExplanationAdd),
      ),
    );
  }
}
