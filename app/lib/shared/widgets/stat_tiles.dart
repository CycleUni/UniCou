import 'package:material_ui/material_ui.dart';

/// A page's key figures: equal tiles side by side. A phone fits three to a row (two with large text), over its whole width.
class StatTiles extends StatelessWidget {
  const StatTiles({super.key, required this.children});

  final List<Widget> children;

  static const _gap = 8.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final large = MediaQuery.textScalerOf(context).scale(14) / 14 > 1.3;
      final perRow = box.maxWidth >= 600 ? (large ? 3 : 5) : (large ? 2 : 3);
      // Rounded down: three thirds may not add up to more than the row.
      final width = ((box.maxWidth - _gap * (perRow - 1)) / perRow).floorToDouble();
      return Wrap(
        spacing: _gap,
        runSpacing: _gap,
        children: [for (final child in children) SizedBox(width: width, child: child)],
      );
    },
  );
}
