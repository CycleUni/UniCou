import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';

/// A container with a horizontal ruled-paper background, drawn with [CustomPaint] (no gradient).
///
/// The first rule sits [lineHeight] below the top (plus [topInset]); rules repeat every [lineHeight].
/// [color] is the paper face (card by default), [lineColor] the rule colour (theme `rule` by default).
class RuledPaper extends StatelessWidget {
  const RuledPaper({super.key, this.lineHeight = 18, this.color, this.lineColor, this.topInset = 0, this.child});

  final double lineHeight;
  final Color? color;
  final Color? lineColor;
  final double topInset;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    return ColoredBox(
      color: color ?? c.card,
      child: CustomPaint(
        painter: RuledPaperPainter(
          lineColor: lineColor ?? c.rule,
          lineHeight: lineHeight,
          strokeWidth: context.ruleWidth,
          topInset: topInset,
        ),
        child: child,
      ),
    );
  }
}

class RuledPaperPainter extends CustomPainter {
  const RuledPaperPainter({required this.lineColor, required this.lineHeight, this.strokeWidth = 1, this.topInset = 0})
    : assert(lineHeight > 0);

  final Color lineColor;
  final double lineHeight;
  final double strokeWidth;
  final double topInset;

  /// Y positions of the rules for a paper of [height]; exposed for tests.
  List<double> rulePositions(double height) => [for (var y = topInset + lineHeight; y <= height; y += lineHeight) y - strokeWidth / 2];

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = lineColor
      ..strokeWidth = strokeWidth
      ..isAntiAlias = false;
    for (final y in rulePositions(size.height)) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(RuledPaperPainter old) =>
      old.lineColor != lineColor || old.lineHeight != lineHeight || old.strokeWidth != strokeWidth || old.topInset != topInset;
}
