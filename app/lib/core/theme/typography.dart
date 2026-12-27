import 'package:material_ui/material_ui.dart';

import 'tokens.dart';
import 'web_fonts.dart';

/// Serif display and headline text (Noto Serif TC Bold, 22 and above) over a sans title and body
/// (Noto Sans TC). Figures that are read as numbers (countdowns, codes, scores, counts, times, seat numbers) are sans at
/// any size: [AppTypography.numeralStyle] and [AppTextStyleX.numerals]. The stamp keeps the serif.
/// Tabular figures everywhere so digits never jitter. Scale: headings 22-28, titles 14-18, body 14,
/// captions 12.
class AppTypography {
  const AppTypography._();

  /// CJK glyphs on the web (assets/fonts, SIL OFL, loaded by [loadWebCjkFont] and [loadDeferredWebFonts]). SDD
  /// §7.1: the web build never fetches fonts from gstatic, so Chinese text needs a font shipped with the app. The
  /// common characters come first, before the first frame; the full Regular follows after it. Bold has only the
  /// common characters, so a rare one in bold text renders in the full Regular. iOS and Android do not ship
  /// either: the families are unknown there and the system CJK font takes over.
  static const cjkFallback = [webCjkFontFamily, webCjkFullFontFamily];

  /// Heading family: Noto Serif TC Bold subset (~4.8k glyphs), on every platform. Characters outside it fall
  /// back to the CJK fallback, so a rare character in a heading renders sans rather than as tofu.
  static const serif = 'NotoSerifTC';

  static const _tabular = [FontFeature.tabularFigures()];

  /// null = the platform's own sans font. Tests that measure real text name a loaded font here: without a name they get
  /// the test font, whose letters are all as wide as they are high.
  static String? debugSans;

  static TextStyle _sans(double size, FontWeight w, double h, Color c, {double ls = 0}) => TextStyle(
    fontFamily: debugSans,
    fontSize: size,
    fontWeight: w,
    height: h,
    letterSpacing: ls,
    color: c,
    fontFamilyFallback: cjkFallback,
    fontFeatures: _tabular,
  );

  static TextStyle _serif(double size, double h, Color c) => TextStyle(
    fontFamily: serif,
    fontSize: size,
    fontWeight: FontWeight.w700,
    height: h,
    color: c,
    fontFamilyFallback: cjkFallback,
    fontFeatures: _tabular,
  );

  /// Serif style at an explicit [size], reserved for display text and the stamp.
  static TextStyle serifStyle(double size, Color color, {double height = 1.3}) => _serif(size, height, color);

  /// Bold sans at an explicit [size] for figures (countdown, code, seat number, time).
  static TextStyle numeralStyle(double size, Color color, {double height = 1.3}) => _sans(size, FontWeight.w700, height, color);

  static TextTheme textTheme(AppPalette p) => TextTheme(
    displayLarge: _serif(40, 1.2, p.ink),
    displayMedium: _serif(34, 1.2, p.ink),
    displaySmall: _serif(30, 1.25, p.ink),
    headlineLarge: _serif(28, 1.3, p.ink),
    headlineMedium: _serif(25, 1.3, p.ink),
    headlineSmall: _serif(22, 1.3, p.ink),
    titleLarge: _sans(18, FontWeight.w700, 1.35, p.ink),
    titleMedium: _sans(16, FontWeight.w700, 1.4, p.ink),
    titleSmall: _sans(14, FontWeight.w700, 1.4, p.ink),
    bodyLarge: _sans(16, FontWeight.w400, 1.55, p.ink),
    bodyMedium: _sans(14, FontWeight.w400, 1.55, p.ink),
    bodySmall: _sans(12, FontWeight.w400, 1.5, p.muted),
    labelLarge: _sans(14, FontWeight.w700, 1.3, p.ink),
    labelMedium: _sans(12, FontWeight.w700, 1.3, p.ink),
    labelSmall: _sans(11, FontWeight.w600, 1.3, p.muted),
  );
}

/// Semantic variants of a ladder style (D41): the color / weight overrides call sites used to spell
/// as `copyWith(color: …, fontWeight: …)` now have names, so a style's role reads at the call site and
/// the weight steps stay on the ladder (w500 medium, w700 strong, w800 extra strong). A null color
/// keeps the style's own.
extension AppTextStyleX on TextStyle {
  /// The same style in another ink (muted captions, accent selection, danger errors).
  TextStyle tinted(Color color) => copyWith(color: color);

  /// w500: the unselected half of a navigation pair.
  TextStyle medium([Color? color]) => copyWith(color: color, fontWeight: FontWeight.w500);

  /// w700: emphasis inside body text, the selected half of a pair.
  TextStyle strong([Color? color]) => copyWith(color: color, fontWeight: FontWeight.w700);

  /// w800: the selected sidebar entry.
  TextStyle extraStrong([Color? color]) => copyWith(color: color, fontWeight: FontWeight.w800);

  /// The same style in the sans family, for text that is a figure. [copyWith] cannot clear a font family, so only a serif
  /// style is rebuilt; any other comes back as it is.
  TextStyle get numerals => fontFamily != AppTypography.serif
      ? this
      : TextStyle(
          fontFamily: AppTypography.debugSans,
          fontFamilyFallback: fontFamilyFallback,
          fontSize: fontSize,
          fontWeight: fontWeight,
          height: height,
          letterSpacing: letterSpacing,
          color: color,
          decoration: decoration,
          fontFeatures: fontFeatures,
        );
}

/// Named ladder variants that are not plain Material slots (D41).
extension AppTextThemeX on TextTheme {
  /// Button labels: labelLarge lifted to 15/1.2 so a label sits centred in the touch target.
  TextStyle get buttonLabel => labelLarge!.copyWith(fontSize: 15, height: 1.2);

  /// The small centred title of the folded running head: titleMedium at 17.
  TextStyle get barTitle => titleMedium!.copyWith(fontSize: 17);
}
