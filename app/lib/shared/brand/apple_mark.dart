import 'package:material_ui/material_ui.dart';

/// Apple's logo for its sign-in button, in the button's own text color. The shape repeats UniAuth's
/// web/src/styles/icons/apple.svg (19x19 box from 18.5,16) and fills its whole height, so that it is as large as
/// Google's G beside it; the logo of the icon font has a margin and looked smaller.
class AppleMark extends StatelessWidget {
  const AppleMark({super.key});

  @override
  Widget build(BuildContext context) {
    final icons = IconTheme.of(context);
    return ExcludeSemantics(
      child: CustomPaint(size: Size.square(icons.size ?? 24), painter: AppleMarkPainter(icons.color ?? const Color(0xFF000000))),
    );
  }
}

class AppleMarkPainter extends CustomPainter {
  const AppleMarkPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 19, size.height / 19);
    canvas.translate(-18.5, -16);
    canvas.drawPath(
      Path()
        ..moveTo(28.223, 20.385)
        ..cubicTo(29.055, 20.385, 30.098, 19.805, 30.719, 19.032)
        ..cubicTo(31.281, 18.331, 31.691, 17.353, 31.691, 16.374)
        ..cubicTo(31.691, 16.242, 31.68, 16.109, 31.656, 16)
        ..cubicTo(30.73, 16.036, 29.617, 16.64, 28.949, 17.449)
        ..cubicTo(28.422, 18.065, 27.941, 19.032, 27.941, 20.022)
        ..cubicTo(27.941, 20.167, 27.965, 20.312, 27.977, 20.36)
        ..cubicTo(28.035, 20.373, 28.129, 20.385, 28.223, 20.385)
        ..close()
        ..moveTo(25.293, 35)
        ..cubicTo(26.43, 35, 26.934, 34.215, 28.352, 34.215)
        ..cubicTo(29.793, 34.215, 30.109, 34.976, 31.375, 34.976)
        ..cubicTo(32.617, 34.976, 33.449, 33.792, 34.234, 32.633)
        ..cubicTo(35.113, 31.304, 35.477, 29.999, 35.5, 29.939)
        ..cubicTo(35.418, 29.915, 33.039, 28.912, 33.039, 26.098)
        ..cubicTo(33.039, 23.658, 34.914, 22.559, 35.02, 22.474)
        ..cubicTo(33.777, 20.638, 31.891, 20.59, 31.375, 20.59)
        ..cubicTo(29.98, 20.59, 28.844, 21.46, 28.129, 21.46)
        ..cubicTo(27.355, 21.46, 26.336, 20.638, 25.129, 20.638)
        ..cubicTo(22.832, 20.638, 20.5, 22.595, 20.5, 26.291)
        ..cubicTo(20.5, 28.586, 21.367, 31.014, 22.434, 32.584)
        ..cubicTo(23.348, 33.913, 24.145, 35, 25.293, 35)
        ..close(),
      Paint()..color = color,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(AppleMarkPainter oldDelegate) => oldDelegate.color != color;
}
