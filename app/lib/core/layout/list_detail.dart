import 'package:material_ui/material_ui.dart';

import '../../shared/paper/rule_divider.dart';
import 'breakpoints.dart';

/// List + detail (SDD §16.5). From `expanded` up both panes show side by side; below that the detail
/// replaces the list when something is selected (callers push a route on compact).
class ListDetail extends StatelessWidget {
  const ListDetail({super.key, required this.list, required this.detail, this.placeholder, this.listWidth = 360});

  final Widget list;

  /// null when nothing is selected.
  final Widget? detail;
  final Widget? placeholder;
  final double listWidth;

  @override
  Widget build(BuildContext context) {
    // Decided by the window size class (SDD §16.5), not by the space left after the navigation rail.
    if (!WindowSize.of(context).showsTwoPanes) return detail ?? list;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(width: listWidth, child: list),
        const RuleDivider(vertical: true),
        Expanded(child: detail ?? placeholder ?? const SizedBox.shrink()),
      ],
    );
  }
}
