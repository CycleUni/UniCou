import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';

/// A hand-drawn-looking brick-red ring around [child] (the correct answer of a poll). The ring is a slightly
/// uneven ellipse that overshoots and does not quite close, like a pen circle.
class RedPenCircle extends StatelessWidget {
  const RedPenCircle({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
    this.strokeWidth,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  /// Pen width; defaults to 2.5 (5 in projector mode).
  final double? strokeWidth;

  @override
  Widget build(BuildContext context) {
    final w = strokeWidth ?? 2.5 * context.ruleWidth;
    return CustomPaint(
      foregroundPainter: RedPenCirclePainter(color: context.appColors.brick, strokeWidth: w),
      child: Padding(padding: padding, child: child),
    );
  }
}

class RedPenCirclePainter extends CustomPainter {
  const RedPenCirclePainter({required this.color, this.strokeWidth = 2.5});

  final Color color;
  final double strokeWidth;

  /// Start angle and sweep of the stroke (radians): 335 degrees leaves a visible gap at the seam.
  static const startAngle = -0.45 * math.pi;
  static const sweep = 1.86 * math.pi;

  /// The ring's points for [size]; exposed for tests.
  List<Offset> points(Size size, {int steps = 64}) {
    final cx = size.width / 2, cy = size.height / 2;
    final rx = math.max(1.0, cx - strokeWidth), ry = math.max(1.0, cy - strokeWidth);
    return [
      for (var i = 0; i <= steps; i++)
        () {
          final t = i / steps;
          final a = startAngle + sweep * t;
          // Slow spiral inward plus a gentle wobble: no two laps coincide, the end never meets the start.
          final r = 1.03 - 0.07 * t + 0.015 * math.sin(a * 3 + 0.6);
          return Offset(cx + rx * r * math.cos(a), cy + ry * r * math.sin(a));
        }(),
    ];
  }

  @override
  void paint(Canvas canvas, Size size) {
    final pts = points(size);
    final path = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (var i = 1; i < pts.length - 1; i++) {
      final mid = (pts[i] + pts[i + 1]) / 2;
      path.quadraticBezierTo(pts[i].dx, pts[i].dy, mid.dx, mid.dy);
    }
    path.lineTo(pts.last.dx, pts.last.dy);
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(RedPenCirclePainter old) => old.color != color || old.strokeWidth != strokeWidth;
}
