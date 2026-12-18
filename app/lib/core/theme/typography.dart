import 'package:material_ui/material_ui.dart';

import 'tokens.dart';
import 'web_fonts.dart';

/// Serif headings (Noto Serif TC Bold) over a sans body (Noto Sans TC). Tabular figures everywhere so
/// digits never jitter. Scale: headings 22-28, section titles 16-18, body 14, captions 12.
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

  static TextStyle _sans(double size, FontWeight w, double h, Color c, {double ls = 0}) => TextStyle(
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

  /// Serif style for ad-hoc headings (cover titles, stamps) at an explicit [size].
  static TextStyle serifStyle(double size, Color color, {double height = 1.3}) => _serif(size, height, color);

  static TextTheme textTheme(AppPalette p) => TextTheme(
    displayLarge: _serif(40, 1.2, p.ink),
    displayMedium: _serif(34, 1.2, p.ink),
    displaySmall: _serif(30, 1.25, p.ink),
    headlineLarge: _serif(28, 1.3, p.ink),
    headlineMedium: _serif(25, 1.3, p.ink),
    headlineSmall: _serif(22, 1.3, p.ink),
    titleLarge: _serif(18, 1.35, p.ink),
    titleMedium: _serif(16, 1.4, p.ink),
    titleSmall: _serif(14, 1.4, p.ink),
    bodyLarge: _sans(16, FontWeight.w400, 1.55, p.ink),
    bodyMedium: _sans(14, FontWeight.w400, 1.55, p.ink),
    bodySmall: _sans(12, FontWeight.w400, 1.5, p.muted),
    labelLarge: _sans(14, FontWeight.w700, 1.3, p.ink),
    labelMedium: _sans(12, FontWeight.w700, 1.3, p.ink),
    labelSmall: _sans(11, FontWeight.w600, 1.3, p.muted),
  );
}
