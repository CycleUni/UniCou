import 'package:material_ui/material_ui.dart';

import '../../core/theme/tokens.dart';

final _cache = <(int, Brightness), ColorScheme>{};

/// Stable index for a course id (not `hashCode`, which may differ between runs on the web).
int courseColorIndex(String courseId) {
  var h = 0;
  for (final c in courseId.codeUnits) {
    h = (h * 31 + c) & 0x7fffffff;
  }
  return h % courseHues.length;
}

/// Book-spine pigment of a course (spine / spineDark / tint / tintDark).
CourseHue courseHue(String courseId) => courseHues[courseColorIndex(courseId)];

/// Compatibility scheme for a course: `primary` is the spine colour, `primaryContainer` the quiet tint.
/// Prefer [courseHue] in new code.
ColorScheme courseScheme(BuildContext context, String courseId) {
  final brightness = Theme.of(context).brightness;
  final i = courseColorIndex(courseId);
  return _cache.putIfAbsent((i, brightness), () {
    final dark = brightness == Brightness.dark;
    final h = courseHues[i];
    final p = dark ? AppTokens.dark : AppTokens.light;
    return ColorScheme(
      brightness: brightness,
      primary: h.spineOf(brightness),
      // Not always white: the ochre and brick-orange pigments take a dark ink (see CourseHue.onSpineOf).
      onPrimary: h.onSpineOf(brightness),
      primaryContainer: h.tintOf(brightness),
      onPrimaryContainer: p.ink,
      secondary: p.inkSoft,
      onSecondary: p.card,
      error: Colors.red,
      onError: Colors.white,
      surface: p.card,
      onSurface: p.ink,
    );
  });
}

/// Container / on-container colours of a course in the current brightness.
({Color background, Color foreground, Color accent}) courseColors(BuildContext context, String courseId) {
  final scheme = courseScheme(context, courseId);
  return (background: scheme.primaryContainer, foreground: scheme.onPrimaryContainer, accent: scheme.primary);
}

/// Timetable block ground. The light tints are almost white, which on a phone in daylight reads the same
/// as the paper and the day header; blocks get a visibly coloured ground (the spine at 16 % over the card)
/// instead. Dark mode does the same with the lighter dark spine at 24 %: the dark tints sit within a few steps of
/// the dark card (indigo and blue-gray read as gray), so blocks of different courses were hard to tell apart.
Color courseBlockColor(CourseHue hue, Brightness brightness, Color card) => brightness == Brightness.light
    ? Color.alphaBlend(hue.spine.withValues(alpha: 0.16), card)
    : Color.alphaBlend(hue.spineDark.withValues(alpha: 0.24), card);
