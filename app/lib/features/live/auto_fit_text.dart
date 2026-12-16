import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../shared/math/math_text.dart';

/// Text that shrinks (in [step] points, down to [minFontSize]) until it fits [maxHeight]. Only when it still does
/// not fit at the floor does it scroll, so the teacher is not asked to scroll for an ordinary long question.
/// [textKey] goes on the [Text] itself.
class AutoFitText extends StatelessWidget {
  const AutoFitText(
    this.data, {
    super.key,
    this.textKey,
    required this.style,
    required this.minFontSize,
    required this.maxHeight,
    this.step = 2,
  });

  final String data;
  final Key? textKey;
  final TextStyle style;
  final double minFontSize;
  final double maxHeight;
  final double step;

  @override
  Widget build(BuildContext context) {
    // Formulas cannot be measured as text: typeset at full size, then shrink the whole block to fit.
    if (mayHaveMath(data)) {
      return LayoutBuilder(
        builder: (context, box) => ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: SizedBox(
              width: box.maxWidth,
              child: MathText(data, textKey: textKey, style: style),
            ),
          ),
        ),
      );
    }
    final scaler = MediaQuery.textScalerOf(context);
    final dir = Directionality.of(context);
    return LayoutBuilder(
      builder: (context, box) {
        final top = style.fontSize ?? 14.0;
        final floor = math.min(minFontSize, top);
        double heightAt(double size) {
          final p = TextPainter(
            text: TextSpan(
              text: data,
              style: style.copyWith(fontSize: size),
            ),
            textDirection: dir,
            textScaler: scaler,
          )..layout(maxWidth: box.maxWidth);
          final h = p.height;
          p.dispose();
          return h;
        }

        var size = top;
        while (size > floor && heightAt(size) > maxHeight) {
          size = math.max(floor, size - step);
        }
        final text = Text(
          data,
          key: textKey,
          style: style.copyWith(fontSize: size),
        );
        if (heightAt(size) <= maxHeight) return text;
        return ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: SingleChildScrollView(child: text),
        );
      },
    );
  }
}
