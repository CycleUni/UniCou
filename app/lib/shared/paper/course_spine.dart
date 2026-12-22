import 'package:material_ui/material_ui.dart';

/// Paints a book spine: a solid color strip, optionally with a pale inner line that suggests the binding.
class SpinePainter extends CustomPainter {
  const SpinePainter({required this.color, this.showLine = true, this.lineInset = 3, this.lineColor});

  final Color color;
  final bool showLine;

  /// Distance of the inner line from the strip's right edge.
  final double lineInset;
  final Color? lineColor;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..color = color
        ..isAntiAlias = false,
    );
    if (showLine && size.width > lineInset + 1) {
      final x = size.width - lineInset - 0.5;
      canvas.drawLine(
        Offset(x, 0),
        Offset(x, size.height),
        Paint()
          ..color =
              lineColor ??
              const Color(0x59FFFFFF) // white at 35%: a faint binding crease on any pigment
          ..strokeWidth = 1
          ..isAntiAlias = false,
      );
    }
  }

  @override
  bool shouldRepaint(SpinePainter old) =>
      old.color != color || old.showLine != showLine || old.lineInset != lineInset || old.lineColor != lineColor;
}

/// A spine-color strip for course rows and cards. Takes the height of its parent: put it in a
/// `Row(crossAxisAlignment: stretch)` inside an `IntrinsicHeight`, or give [height]. Flush against a
/// card's left edge by default (10 px, square); [rounded] is the inset form inside a rounded object
/// card — a narrower bar with fully rounded ends, clear of the card's corners.
class CourseSpine extends StatelessWidget {
  const CourseSpine({super.key, required this.color, this.width = 10, this.height, this.showLine = false, this.rounded = false});

  final Color color;
  final double width;
  final double? height;
  final bool showLine;
  final bool rounded;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: SizedBox(
      width: width,
      height: height,
      child: rounded
          ? DecoratedBox(
              decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(width / 2)),
            )
          : CustomPaint(
              painter: SpinePainter(color: color, showLine: showLine, lineInset: 2),
            ),
    ),
  );
}
