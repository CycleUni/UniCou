import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';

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

/// The word "UniCou" drawn for the brand (no font): 12-unit round strokes whose "n" and "u" are the arch of the mark.
/// Paints in a 272 x 71 design box. tool/generate_brand_svgs.py repeats the same numbers.
class UniCouWordPainter extends CustomPainter {
  const UniCouWordPainter({required this.color});

  final Color color;

  static const designSize = Size(272, 71);
  static const stroke = 12.0;

  static Path letters() {
    const small = Radius.circular(13);
    return Path()
      // U
      ..moveTo(6, 6)
      ..lineTo(6, 47)
      ..arcToPoint(const Offset(42, 47), radius: const Radius.circular(18), clockwise: false)
      ..lineTo(42, 6)
      // n
      ..moveTo(62, 65)
      ..lineTo(62, 42)
      ..arcToPoint(const Offset(88, 42), radius: small)
      ..lineTo(88, 65)
      // i
      ..moveTo(108, 29)
      ..lineTo(108, 65)
      // C
      ..moveTo(170, 13.6)
      ..arcToPoint(const Offset(170, 57.4), radius: const Radius.elliptical(25, 29.5), largeArc: true, clockwise: false)
      // o
      ..addOval(const Rect.fromLTRB(188, 29, 220, 65))
      // u
      ..moveTo(240, 29)
      ..lineTo(240, 52)
      ..arcToPoint(const Offset(266, 52), radius: small, clockwise: false)
      ..lineTo(266, 29);
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / designSize.width, size.height / designSize.height);
    canvas.drawPath(
      letters(),
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.drawCircle(const Offset(108, 8), 7.2, Paint()..color = color);
    canvas.restore();
  }

  @override
  bool shouldRepaint(UniCouWordPainter old) => old.color != color;
}

/// Mark plus the drawn "UniCou" word, spaced like assets/brand/lockup_horizontal.svg: the word is 0.51 of the mark size high
/// and starts at the edge of the mark's box, whose own margin is the gap. No tile behind the mark: it sits on the page.
/// Announced as "UniCou".
class UniCouLogo extends StatelessWidget {
  const UniCouLogo({super.key, this.markSize = 44, this.textColor});

  final double markSize;

  /// Defaults to the theme ink.
  final Color? textColor;

  /// Height of the word against the mark size.
  static const wordRatio = 0.51;

  @override
  Widget build(BuildContext context) {
    final height = markSize * wordRatio;
    const box = UniCouWordPainter.designSize;
    return Semantics(
      label: 'UniCou',
      child: ExcludeSemantics(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            UniCouMark(size: markSize),
            CustomPaint(
              key: const ValueKey('unicou-word'),
              size: Size(height * box.width / box.height, height),
              painter: UniCouWordPainter(color: textColor ?? context.appColors.ink),
            ),
          ],
        ),
      ),
    );
  }
}

/// [text] with every "UniCou" in it drawn as the brand's word, standing on the line and as high as its capitals. Read out as plain
/// text; it grows with the text size setting.
class UniCouBrandText extends StatelessWidget {
  const UniCouBrandText(this.text, {super.key, required this.style});

  final String text;
  final TextStyle style;

  static const _name = 'UniCou';

  /// Height of the word against the font size.
  static const capRatio = 0.78;

  @override
  Widget build(BuildContext context) {
    final height = (style.fontSize ?? 14) * capRatio;
    const box = UniCouWordPainter.designSize;
    final word = WidgetSpan(
      alignment: PlaceholderAlignment.aboveBaseline,
      baseline: TextBaseline.alphabetic,
      child: CustomPaint(
        key: const ValueKey('unicou-word'),
        size: Size(height * box.width / box.height, height),
        painter: UniCouWordPainter(color: style.color ?? context.appColors.ink),
      ),
    );
    return Text.rich(
      TextSpan(
        children: [
          for (final (i, part) in text.split(_name).indexed) ...[if (i > 0) word, if (part.isNotEmpty) TextSpan(text: part)],
        ],
      ),
      style: style,
      semanticsLabel: text,
    );
  }
}
