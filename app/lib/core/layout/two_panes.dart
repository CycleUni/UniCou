import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';
import '../../shared/paper/rule_divider.dart';
import 'fold_split.dart';

/// Two panes beside each other, each scrolling on its own, sharing the width [firstFlex] to [secondFlex]; on a half-open
/// foldable they meet at the fold instead.
class TwoPanes extends StatelessWidget {
  const TwoPanes({super.key, this.firstFlex = 1, this.secondFlex = 1, this.dividerKey, required this.first, required this.second});

  final int firstFlex;
  final int secondFlex;
  final Key? dividerKey;
  final Widget first;
  final Widget second;

  @override
  Widget build(BuildContext context) => FoldSplit(
    builder: (context, width, cut) => Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(width: cut?.first ?? (width - context.ruleWidth) / (firstFlex + secondFlex) * firstFlex, child: first),
        if (cut == null) RuleDivider(key: dividerKey, vertical: true) else SizedBox(key: dividerKey, width: cut.gap),
        Expanded(key: const ValueKey('second-pane'), child: second),
      ],
    ),
  );
}
