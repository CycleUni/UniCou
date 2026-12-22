import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/typography.dart';

/// Brand-only colors that have no UI token (the UI brick #A34A2A is reserved for "now" states; the logo
/// spine uses the lighter brand brick). Everything else comes from the theme.
class BrandColors {
  const BrandColors._();

  /// Spine on light grounds.
  static const brickDeep = Color(0xFFC9693E);

  /// Spine on dark grounds and on the blue app icon.
  static const brickLight = Color(0xFFE08A5F);
}

/// The UniCou mark: a card that is a "U" (solid U, rounded top corners) whose front half of the left stem is
/// a brick-red book spine that follows the curve of the U's bottom. Geometry in a 120x120 box; the art is
/// 64 wide and 64 tall, centred. Single source of the shape: tool/brand_icons/generate_brand_icons_test.dart and
/// tool/generate_brand_svgs.py (assets/brand) repeat the same numbers.
class UniCouMark extends StatelessWidget {
  const UniCouMark({super.key, this.size = 48, this.bodyColor, this.spineColor});

  final double size;

  /// Defaults: light theme accent blue, dark theme ink.
  final Color? bodyColor;

  /// Defaults: light [BrandColors.brickDeep], dark [BrandColors.brickLight].
  final Color? spineColor;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final c = context.appColors;
    return ExcludeSemantics(
      child: CustomPaint(
        size: Size.square(size),
        painter: UniCouMarkPainter(
          bodyColor: bodyColor ?? (dark ? c.ink : c.accent),
          spineColor: spineColor ?? (dark ? BrandColors.brickLight : BrandColors.brickDeep),
        ),
      ),
    );
  }
}

/// Paints the mark scaled to fill the canvas (the 120-unit design box maps to the canvas size).
class UniCouMarkPainter extends CustomPainter {
  const UniCouMarkPainter({required this.bodyColor, required this.spineColor});

  final Color bodyColor;
  final Color spineColor;

  /// U outline in the 120x120 design box (corner radius 8 included).
  static Path outline() {
    const r = Radius.circular(8);
    return Path()
      ..moveTo(28, 34)
      ..arcToPoint(const Offset(36, 26), radius: r)
      ..lineTo(42, 26)
      ..arcToPoint(const Offset(50, 34), radius: r)
      ..lineTo(50, 62)
      ..arcToPoint(const Offset(70, 62), radius: const Radius.circular(10), clockwise: false)
      ..lineTo(70, 34)
      ..arcToPoint(const Offset(78, 26), radius: r)
      ..lineTo(84, 26)
      ..arcToPoint(const Offset(92, 34), radius: r)
      ..lineTo(92, 62)
      ..arcToPoint(const Offset(28, 62), radius: const Radius.circular(32))
      ..close();
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 120, size.height / 120);
    final u = outline();
    canvas.drawPath(
      u,
      Paint()
        ..color = bodyColor
        ..isAntiAlias = true,
    );
    canvas.clipPath(u, doAntiAlias: true);
    canvas.drawRect(
      const Rect.fromLTWH(20, 20, 19, 90),
      Paint()
        ..color = spineColor
        ..isAntiAlias = true,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(UniCouMarkPainter old) => old.bodyColor != bodyColor || old.spineColor != spineColor;
}

/// Mark plus the serif "UniCou" word, spaced like assets/brand/lockup_horizontal.svg (gap 0.2 and type
/// 0.533 of the mark size). No tile behind the mark: it sits on the page. Announced as "UniCou".
class UniCouLogo extends StatelessWidget {
  const UniCouLogo({super.key, this.markSize = 44, this.textColor});

  final double markSize;

  /// Defaults to the theme ink.
  final Color? textColor;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'UniCou',
      child: ExcludeSemantics(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            UniCouMark(size: markSize),
            SizedBox(width: markSize * 0.2),
            // Wordmark is chrome, not content: never selectable, never I-beam.
            SelectionContainer.disabled(
              child: Text('UniCou', style: AppTypography.serifStyle(markSize * 0.5333, textColor ?? context.appColors.ink, height: 1.0)),
            ),
          ],
        ),
      ),
    );
  }
}
