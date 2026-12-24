import 'package:material_ui/material_ui.dart';

/// Two groups of a scrolling page: beside each other when [two], one under the other otherwise. The groups stay in the
/// same place in the tree, so a fold, a rotation or a resize only moves them (a half-typed field stays as it is).
class TwoColumns extends StatelessWidget {
  const TwoColumns({
    super.key,
    required this.name,
    required this.two,
    required this.gap,
    this.stackedGap,
    required this.first,
    required this.second,
  });

  /// Names the arrangement for tests: `<name>-two-columns` or `<name>-one-column`.
  final String name;

  /// The window has room for two; large text on a page with little width of its own (a rail, a status strip beside it) still
  /// stacks them, or every other word would break.
  final bool two;

  /// The least width of the page, divided by the text size, for two columns.
  static const _minWidth = 420.0;

  /// Between the columns.
  final double gap;

  /// Between the groups when stacked; [gap] unless given.
  final double? stackedGap;
  final Widget first;
  final Widget second;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => _columns(two && box.maxWidth / (MediaQuery.textScalerOf(context).scale(14) / 14) >= _minWidth),
  );

  Widget _columns(bool two) => Flex(
    direction: two ? Axis.horizontal : Axis.vertical,
    crossAxisAlignment: two ? CrossAxisAlignment.start : CrossAxisAlignment.stretch,
    children: [
      _group(first, two),
      SizedBox.square(key: ValueKey('$name-${two ? 'two-columns' : 'one-column'}'), dimension: two ? gap : stackedGap ?? gap),
      _group(second, two),
    ],
  );

  // Flex 0 is laid out at its own height, like a plain child: the page's scroll view gives no height to share.
  Widget _group(Widget child, bool two) => Flexible(flex: two ? 1 : 0, fit: two ? FlexFit.tight : FlexFit.loose, child: child);
}
