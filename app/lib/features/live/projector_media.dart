import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_icons.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/decode_size.dart';
import '../activities/media_image.dart';

/// An uploaded image (question or option media) for the classroom projector: shown whole, keeping its aspect
/// ratio, never larger than [maxHeight] x [maxWidth] so a big picture cannot push the layout out of the
/// screen. Loaded through the same authorised download path as [MediaImage] ([mediaBytesProvider]).
class ProjectorMedia extends ConsumerWidget {
  const ProjectorMedia({
    super.key,
    required this.fileId,
    required this.maxHeight,
    this.maxWidth = double.infinity,
    this.alignment = AlignmentDirectional.centerStart,
  });

  final String fileId;
  final double maxHeight;
  final double maxWidth;
  final AlignmentGeometry alignment;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bytes = ref.watch(mediaBytesProvider((fileId: fileId, url: null)));
    final c = context.appColors;
    final side = maxHeight < 96 ? maxHeight : 96.0;
    final placeholder = SizedBox.square(
      dimension: side,
      child: Center(child: bytes.isLoading ? const USpinner(size: 28, strokeWidth: 3) : Icon(AppIcons.imageOff, color: c.muted, size: 36)),
    );
    final data = bytes.value;
    return Semantics(
      image: true,
      child: Align(
        key: ValueKey('projector-media-$fileId'),
        alignment: alignment,
        child: data == null || data.isEmpty
            ? placeholder
            : ConstrainedBox(
                constraints: BoxConstraints(maxHeight: maxHeight, maxWidth: maxWidth),
                child: Image.memory(
                  data,
                  cacheHeight: decodePixels(context, maxHeight),
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) => placeholder,
                ),
              ),
      ),
    );
  }
}
