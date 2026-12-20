import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_icons.dart';
import '../../shared/ui/ui.dart';
import '../../shared/uploads/upload_repository.dart';
import '../../shared/widgets/decode_size.dart';

/// Bytes of an uploaded image: through [url] when the backend already signed one (`file_url`), else a
/// fresh download token for [fileId] (item / option media, T-QST-10).
/// No automatic retry: a missing / expired file stays a placeholder instead of hammering the server.
final mediaBytesProvider = FutureProvider.autoDispose.family<Uint8List, ({String fileId, String? url})>((ref, k) {
  final repo = ref.watch(uploadRepositoryProvider);
  final url = k.url;
  return url != null ? repo.fetchUrl(url) : repo.download(k.fileId);
}, retry: (_, _) => null);

/// An uploaded image (question / option media, image answers), loaded through the authorised download path.
class MediaImage extends ConsumerWidget {
  const MediaImage({super.key, required this.fileId, this.url, this.height = 160, this.onTap});

  final String fileId;
  final String? url;
  final double height;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bytes = ref.watch(mediaBytesProvider((fileId: fileId, url: url)));
    final scheme = Theme.of(context).colorScheme;
    final placeholder = Container(
      height: height,
      width: height,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: scheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(8)),
      child: bytes.isLoading ? const USpinner(size: 20, strokeWidth: 2) : Icon(AppIcons.imageOff, color: scheme.outline),
    );
    final data = bytes.value;
    final child = data == null || data.isEmpty
        ? placeholder
        : ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.memory(
              data,
              height: height,
              cacheHeight: decodePixels(context, height),
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) => placeholder,
            ),
          );
    final tap = onTap ?? (data == null || data.isEmpty ? null : () => _showFull(context, data));
    return Semantics(
      image: true,
      child: UTappable(key: ValueKey('media-$fileId'), onTap: tap, builder: (_, _) => child),
    );
  }

  static void _showFull(BuildContext context, Uint8List data) => showUDialog<void>(
    context: context,
    builder: (context) => UDialog(
      contentPadding: EdgeInsets.zero,
      content: InteractiveViewer(
        child: Image.memory(
          data,
          cacheWidth: decodePixels(context, MediaQuery.sizeOf(context).width),
          fit: BoxFit.contain,
          errorBuilder: (_, _, _) => const SizedBox.shrink(),
        ),
      ),
    ),
  );
}
