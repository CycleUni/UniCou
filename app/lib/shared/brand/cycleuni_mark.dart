import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// The CycleUni mark: an open "C" arc with a brick-red dot at its opening. Geometry and colors repeat
/// UniAuth's vendor/cycleuni-logo/cycleuni-icon-transparent-{light,dark}.svg (120x120 box: arc center
/// 60,60 radius 26, stroke 14 round caps, dot at 86,60 radius 7). This is the parent brand, shown where
/// the account itself is CycleUni's (sign-in), as opposed to [UniCouMark] for the product.
class CycleUniMark extends StatelessWidget {
  const CycleUniMark({super.key, this.size = 48});

  final double size;

  /// Arc on light grounds (SVG light variant).
  static const arcLight = Color(0xFF1C2140);

  /// Arc on dark grounds (SVG dark variant).
  static const arcDark = Color(0xFFF5F1E8);

  /// The dot, same in both variants.
  static const dot = Color(0xFFE5533C);

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return ExcludeSemantics(
      child: CustomPaint(
        size: Size.square(size),
        painter: CycleUniMarkPainter(arcColor: dark ? arcDark : arcLight),
      ),
    );
  }
}

/// Paints the mark scaled to fill the canvas (the 120-unit design box maps to the canvas size).
class CycleUniMarkPainter extends CustomPainter {
  const CycleUniMarkPainter({required this.arcColor});

  final Color arcColor;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 120, size.height / 120);
    // SVG: M76.01 39.51 A26 26 0 1 0 76.01 80.49 — start/end at -52/+52 degrees on the circle centred
    // 60,60, the long way around the left side.
    const start = -52 * math.pi / 180;
    canvas.drawArc(
      Rect.fromCircle(center: const Offset(60, 60), radius: 26),
      start,
      -(360 - 104) * math.pi / 180,
      false,
      Paint()
        ..color = arcColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 14
        ..strokeCap = StrokeCap.round
        ..isAntiAlias = true,
    );
    canvas.drawCircle(
      const Offset(86, 60),
      7,
      Paint()
        ..color = CycleUniMark.dot
        ..isAntiAlias = true,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(CycleUniMarkPainter old) => old.arcColor != arcColor;
}
