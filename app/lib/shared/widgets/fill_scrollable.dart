import 'package:material_ui/material_ui.dart';

/// Lets pull-to-refresh work on content that does not fill the screen (an empty or error state): an
/// always-scrollable view at least as tall as the space it gets, with [child] centred. Inside an unbounded
/// parent (already in a scroll view) it is just [child].
class FillScrollable extends StatelessWidget {
  const FillScrollable({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) => !c.hasBoundedHeight
        ? child
        : SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: c.maxHeight),
              child: Center(child: child),
            ),
          ),
  );
}
