import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Lets pull-to-refresh work on content that does not fill the screen (an empty or error state): an
/// always-scrollable view at least as tall as the space it gets (less what a floating bar covers), with [child]
/// centred. Inside an unbounded parent (already in a scroll view) it is just [child].
class FillScrollable extends StatelessWidget {
  const FillScrollable({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) => !c.hasBoundedHeight
        ? child
        : SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: math.max(0, c.maxHeight - MediaQuery.paddingOf(context).bottom)),
              child: Center(child: child),
            ),
          ),
  );
}
