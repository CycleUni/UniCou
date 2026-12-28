import 'package:material_ui/material_ui.dart';

/// The one column a page's parts stand in on a wide window: its tabs, buttons and lists share their edges. On a phone it is
/// the width of the screen.
class PageColumn extends StatelessWidget {
  const PageColumn({super.key, this.maxWidth = list, required this.child});

  /// Lists and records.
  static const list = 840.0;

  /// The pages of one exam or question, which share [ActivityPageNav], and tables.
  static const wide = 960.0;

  /// A form 720 wide, with the page margin around it.
  static const form = 752.0;

  final double maxWidth;
  final Widget child;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    // As tall as the child where the page gives no height (a page's head).
    heightFactor: 1,
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      // The column is as wide as it may be, whatever stands in it: its edges stay put from page to page.
      child: SizedBox(width: double.infinity, child: child),
    ),
  );
}
