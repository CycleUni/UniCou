import 'package:material_ui/material_ui.dart';

import '../ui/ui.dart';

/// Static placeholder block for loading states (no shimmer animation, so goldens and tests settle).
class SkeletonBox extends StatelessWidget {
  const SkeletonBox({super.key, this.width, this.height = 16});
  final double? width;
  final double height;

  @override
  Widget build(BuildContext context) => Container(
    width: width,
    height: height,
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(AppRadius.button),
    ),
  );
}

/// [count] skeleton cards or rows.
class SkeletonList extends StatelessWidget {
  const SkeletonList({super.key, this.count = 3, this.itemHeight = 72});
  final int count;
  final double itemHeight;

  @override
  Widget build(BuildContext context) => SelectionContainer.disabled(
    child: ListView.separated(
      key: const ValueKey('skeleton'),
      padding: const EdgeInsets.all(16) + EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
      itemCount: count,
      separatorBuilder: (_, _) => const SizedBox(height: 12),
      itemBuilder: (_, _) => UObjectCard(
        padding: const EdgeInsets.all(16),
        child: SizedBox(
          height: itemHeight - 32,
          // Short rows (dense lists) get one bar; two bars need ≥ 36 px.
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: itemHeight - 32 >= 36 ? MainAxisAlignment.spaceBetween : MainAxisAlignment.center,
            children: [const SkeletonBox(width: 180), if (itemHeight - 32 >= 36) const SkeletonBox(width: 90, height: 12)],
          ),
        ),
      ),
    ),
  );
}
