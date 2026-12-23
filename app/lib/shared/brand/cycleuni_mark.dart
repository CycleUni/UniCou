import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// The CycleUni mark: an open "C" arc with a brick-red dot at its opening. Geometry and colors repeat
/// UniAuth's vendor/cycleuni-logo/cycleuni-icon-transparent-{light,dark}.svg (120x120 box: arc center
/// 60,60 radius 26, stroke 14 round caps, dot at 86,60 radius 7). This is the parent brand, shown where
/// the account itself is CycleUni's (sign-in), as opposed to [UniCouMark] for the product.
class CycleUniMark extends StatelessWidget {
  const CycleUniMark({super.key, double this.size = 48}) : _icon = false;

  /// In a button, in an icon's place: without the empty border of the design box, as large as the icons beside it,
  /// and the arc in the button's own text color (the ground is the accent, not paper).
  const CycleUniMark.icon({super.key}) : size = null, _icon = true;

  final double? size;
  final bool _icon;

  /// Arc on light grounds (SVG light variant).
  static const arcLight = Color(0xFF1C2140);

  /// Arc on dark grounds (SVG dark variant).
  static const arcDark = Color(0xFFF5F1E8);

  /// The dot, same in both variants.
  static const dot = Color(0xFFE5533C);

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final icons = IconTheme.of(context);
    final arc = dark ? arcDark : arcLight;
    return ExcludeSemantics(
      child: CustomPaint(
        size: Size.square(size ?? icons.size ?? 24),
        painter: CycleUniMarkPainter(arcColor: _icon ? icons.color ?? arc : arc, trimmed: _icon),
      ),
    );
  }
}

/// Paints the mark scaled to fill the canvas: the 120-unit design box, or with [trimmed] the drawn part of it (27 to 93).
class CycleUniMarkPainter extends CustomPainter {
  const CycleUniMarkPainter({required this.arcColor, this.trimmed = false});

  final Color arcColor;
  final bool trimmed;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    final box = trimmed ? 66.0 : 120.0;
    canvas.scale(size.width / box, size.height / box);
    if (trimmed) canvas.translate(-27, -27);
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
  bool shouldRepaint(CycleUniMarkPainter old) => old.arcColor != arcColor || old.trimmed != trimmed;
}
