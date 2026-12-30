import 'package:material_ui/material_ui.dart';

import '../paper/rule_divider.dart';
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

/// [count] skeleton cards, or hairline rows with [ruled] (for a list of [UListRow]s, so that nothing changes shape once it loads).
class SkeletonList extends StatelessWidget {
  const SkeletonList({super.key, this.count = 3, this.itemHeight = 72, this.ruled = false});
  final int count;
  final double itemHeight;
  final bool ruled;

  @override
  Widget build(BuildContext context) => SelectionContainer.disabled(
    child: ListView.separated(
      key: const ValueKey('skeleton'),
      // Under the head of a page the page scrolls, not the skeleton in it.
      shrinkWrap: _inScroll(context),
      physics: _inScroll(context) ? const NeverScrollableScrollPhysics() : null,
      padding: const EdgeInsets.all(16).clearOfBottom(context),
      itemCount: count,
      separatorBuilder: (_, _) => SizedBox(height: ruled ? 0 : 12),
      itemBuilder: (_, i) => ruled
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (i == 0) const RuleDivider(),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: 16),
                  child: _bars,
                ),
                const RuleDivider(),
              ],
            )
          : UObjectCard(padding: const EdgeInsets.all(16), child: _bars),
    ),
  );

  static bool _inScroll(BuildContext context) => Scrollable.maybeOf(context, axis: Axis.vertical) != null;

  // Short rows (dense lists) get one bar; two bars need ≥ 36 px.
  Widget get _bars => SizedBox(
    height: itemHeight - 32,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: itemHeight - 32 >= 36 ? MainAxisAlignment.spaceBetween : MainAxisAlignment.center,
      children: [const SkeletonBox(width: 180), if (itemHeight - 32 >= 36) const SkeletonBox(width: 90, height: 12)],
    ),
  );
}
