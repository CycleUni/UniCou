import 'package:material_ui/material_ui.dart';

/// Seeds for course colours; a course keeps its colour wherever it appears (timetable blocks, lists).
const _seeds = [
  Color(0xFF1E88E5),
  Color(0xFF43A047),
  Color(0xFFF4511E),
  Color(0xFF8E24AA),
  Color(0xFF00897B),
  Color(0xFFFFB300),
  Color(0xFFD81B60),
  Color(0xFF5E35B1),
  Color(0xFF6D4C41),
  Color(0xFF00ACC1),
];

final _cache = <(int, Brightness), ColorScheme>{};

/// Stable index for a course id (not `hashCode`, which may differ between runs on the web).
int courseColorIndex(String courseId) {
  var h = 0;
  for (final c in courseId.codeUnits) {
    h = (h * 31 + c) & 0x7fffffff;
  }
  return h % _seeds.length;
}

/// The whole colour scheme of a course in the current brightness (for filled course-coloured surfaces).
ColorScheme courseScheme(BuildContext context, String courseId) {
  final brightness = Theme.of(context).brightness;
  final i = courseColorIndex(courseId);
  return _cache.putIfAbsent((i, brightness), () => ColorScheme.fromSeed(seedColor: _seeds[i], brightness: brightness));
}

/// Container / on-container colours of a course in the current brightness.
({Color background, Color foreground, Color accent}) courseColors(BuildContext context, String courseId) {
  final scheme = courseScheme(context, courseId);
  return (background: scheme.primaryContainer, foreground: scheme.onPrimaryContainer, accent: scheme.primary);
}
