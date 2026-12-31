import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';

/// [text] (who is reading) faintly over [child], again and again and aslant, so a photo of the screen carries it.
///
/// It lies over [child]'s own box, so put it around the scroll view, not inside: only what is in view is painted, and a
/// scroll does not paint it again. It takes no press, selection or semantics, and does not change the layout.
class PaperWatermark extends StatelessWidget {
  const PaperWatermark({super.key, required this.text, required this.child}) : _overPicture = false;

  /// Over an enlarged picture, whose colours are anyone's guess.
  const PaperWatermark.overPicture({super.key, required this.text, required this.child}) : _overPicture = true;

  /// Null or empty: no mark.
  final String? text;
  final Widget child;
  final bool _overPicture;

  /// Of the ink over the paper: its text stays AA.
  static const opacity = 0.06;

  /// The mark [context] is under, for what opens outside the page.
  static String? textOf(BuildContext context) => context.getInheritedWidgetOfExactType<_Marked>()?.text;

  @override
  Widget build(BuildContext context) {
    final text = (this.text?.isEmpty ?? true) ? null : this.text;
    return _Marked(
      text: text,
      // The same tree with and without a mark: the paper keeps its state when the limits are lifted.
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          RepaintBoundary(child: child),
          if (text != null)
            Positioned.fill(
              child: IgnorePointer(
                child: ExcludeSemantics(
                  child: RepaintBoundary(
                    child: CustomPaint(
                      key: const ValueKey('paper-watermark'),
                      painter: _MarkPainter(text, _style(context), Directionality.of(context)),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  TextStyle _style(BuildContext context) {
    final base = Theme.of(context).textTheme.bodyLarge ?? const TextStyle();
    return base.copyWith(
      fontSize: 16,
      color: _overPicture ? Colors.white.withValues(alpha: 0.14) : context.appColors.ink.withValues(alpha: opacity),
      shadows: _overPicture ? [Shadow(color: Colors.black.withValues(alpha: 0.14), offset: const Offset(1, 1))] : null,
    );
  }
}

class _Marked extends InheritedWidget {
  const _Marked({required this.text, required super.child});
  final String? text;

  @override
  bool updateShouldNotify(_Marked old) => text != old.text;
}

class _MarkPainter extends CustomPainter {
  // A name's glyphs may arrive after the first paint (web fonts).
  _MarkPainter(this.text, this.style, this.direction) : super(repaint: PaintingBinding.instance.systemFonts);

  final String text;
  final TextStyle style;
  final TextDirection direction;

  static const _angle = -math.pi / 6;
  static const _between = 56.0;
  static const _rowHeight = 96.0;

  @override
  void paint(Canvas canvas, Size size) {
    final mark = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: direction,
      maxLines: 1,
    )..layout();
    final step = mark.width + _between;
    // Turned about the middle, a square as wide as the diagonal covers every corner.
    final reach = size.bottomRight(Offset.zero).distance / 2;
    canvas
      ..save()
      ..clipRect(Offset.zero & size)
      ..translate(size.width / 2, size.height / 2)
      ..rotate(_angle);
    // Rows go out from the middle, so a short paper has one too; every other one is half a step along.
    final rows = (reach / _rowHeight).ceil();
    for (var row = -rows; row <= rows; row++) {
      for (var x = -reach - (row.isOdd ? step / 2 : 0); x < reach; x += step) {
        mark.paint(canvas, Offset(x, row * _rowHeight - mark.height / 2));
      }
    }
    canvas.restore();
    mark.dispose();
  }

  @override
  bool shouldRepaint(_MarkPainter old) => text != old.text || style != old.style || direction != old.direction;
}
