import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';

/// A 1px dotted leader line in `line` (the dots between a handout contents entry and its page note).
class DottedLine extends StatelessWidget {
  const DottedLine({super.key});

  @override
  Widget build(BuildContext context) {
    final w = context.ruleWidth;
    return ExcludeSemantics(
      child: CustomPaint(
        painter: _DottedPainter(context.appColors.line, w),
        child: SizedBox(height: w, width: double.infinity),
      ),
    );
  }
}

class _DottedPainter extends CustomPainter {
  _DottedPainter(this.color, this.width);
  final Color color;
  final double width;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    final step = width * 4;
    for (var x = 0.0; x < size.width; x += step) {
      canvas.drawRect(Rect.fromLTWH(x, 0, width, width), paint);
    }
  }

  @override
  bool shouldRepaint(_DottedPainter old) => old.color != color || old.width != width;
}
