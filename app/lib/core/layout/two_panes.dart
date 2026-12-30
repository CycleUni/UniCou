import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';
import '../../shared/paper/rule_divider.dart';
import 'fold_split.dart';

/// Two columns beside each other in the page's own scroll view, sharing the width [firstFlex] to [secondFlex]; on a half-open
/// foldable they meet at the fold instead. Neither scrolls on its own: the page moves as a whole, wherever the pointer is.
class TwoPanes extends StatelessWidget {
  const TwoPanes({super.key, this.firstFlex = 1, this.secondFlex = 1, this.dividerKey, required this.first, required this.second});

  final int firstFlex;
  final int secondFlex;
  final Key? dividerKey;
  final Widget first;
  final Widget second;

  @override
  Widget build(BuildContext context) => FoldSplit(
    builder: (context, width, cut) {
      final start = cut?.first ?? (width - context.ruleWidth) / (firstFlex + secondFlex) * firstFlex;
      final gap = cut?.gap ?? context.ruleWidth;
      return Stack(
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(width: start, child: first),
              SizedBox(width: gap),
              Expanded(key: const ValueKey('second-pane'), child: second),
            ],
          ),
          // As tall as the taller column.
          PositionedDirectional(
            start: start,
            top: 0,
            bottom: 0,
            width: gap,
            child: cut == null ? RuleDivider(key: dividerKey, vertical: true) : SizedBox(key: dividerKey),
          ),
        ],
      );
    },
  );
}
