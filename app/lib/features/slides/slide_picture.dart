import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/realtime/live_controller.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../../shared/uploads/upload_repository.dart';
import '../../shared/widgets/decode_size.dart';
import '../activities/media_viewer.dart';
import 'slides_repository.dart';

/// The slide page a question was asked on, or null (most questions have none). Kept while the question is on
/// screen, so enlarging it never needs the signed URL again.
final _questionSlideProvider = FutureProvider.autoDispose.family<Uint8List?, String>(
  (ref, activityId) async {
    // Every student is shown the question at the same moment: spread the asking over the class.
    final turn = Completer<void>();
    spreadFetch(turn.complete);
    await turn.future;
    if (!ref.mounted) return null;
    final url = await ref.read(slidesRepositoryProvider).questionPage(activityId);
    if (url == null || !ref.mounted) return null;
    return ref.read(uploadRepositoryProvider).fetchUrl(url);
  },
  // The question stands without it.
  retry: (_, _) => null,
);

/// SDD §22.51.3: that page small above the student's question, large with zoom on a tap. Takes no room until it
/// is there, and none when the question has no page or it cannot be read.
class QuestionSlide extends ConsumerWidget {
  const QuestionSlide({super.key, required this.activityId});
  final String activityId;

  static const double height = 160;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = ref.watch(_questionSlideProvider(activityId)).value;
    if (data == null || data.isEmpty) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Center(
        child: Zoomable(
          data: data,
          label: l10n.liveSlidePicture,
          builder: (context, open) => Semantics(
            image: true,
            label: l10n.liveSlidePicture,
            hint: l10n.mediaZoom,
            child: UTappable(
              key: const ValueKey('question-slide'),
              onTap: open,
              builder: (_, _) => Stack(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(AppRadius.card),
                    child: Image.memory(
                      data,
                      height: height,
                      cacheHeight: decodePixels(context, height),
                      fit: BoxFit.contain,
                      errorBuilder: (_, _, _) => const SizedBox.shrink(),
                    ),
                  ),
                  const PositionedDirectional(end: 6, bottom: 6, child: ZoomMark()),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
