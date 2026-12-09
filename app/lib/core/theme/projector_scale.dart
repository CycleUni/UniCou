import 'dart:math' as math;
import 'dart:ui' show Size;

import 'package:flutter/painting.dart' show EdgeInsets;

/// The main projector text is sized from the screen's short side, so it is the same share of the screen on a
/// 16:9 wall display, a 4:3 classroom projector and a portrait tablet: short side / 18, never under 28 sp
/// (readable from the back row) and never over 64 sp.
const projectorMinFontSize = 28.0;
const projectorMaxFontSize = 64.0;
const projectorFontDivisor = 18.0;

/// The theme size the projector's main text (the question, the page heading: `headlineMedium`) is anchored to:
/// the text scale is chosen so that text comes out at [projectorFontSize].
const projectorBaseFontSize = 25.0;

/// Pure: the size in sp of the main projector text on a screen of [size].
double projectorFontSize(Size size) => (size.shortestSide / projectorFontDivisor).clamp(projectorMinFontSize, projectorMaxFontSize);

/// The text scale that brings [projectorBaseFontSize] to [projectorFontSize] (1.6 on a 1280×720 screen).
double projectorTextScaleFor(Size size) => projectorFontSize(size) / projectorBaseFontSize;

/// How the screen is cut: a wide display (16:9, 16:10), a squarer one (4:3) or an upright one.
enum ProjectorShape { wide, standard, portrait }

ProjectorShape projectorShapeOf(Size size) {
  if (size.height <= 0) return ProjectorShape.wide;
  final ratio = size.width / size.height;
  if (ratio >= 1.55) return ProjectorShape.wide;
  if (ratio >= 1.0) return ProjectorShape.standard;
  return ProjectorShape.portrait;
}

/// Margins that keep content off the edges (projectors crop and bezels cover): a few percent of the screen.
EdgeInsets projectorSafeInsets(Size size) {
  final short = size.shortestSide;
  return EdgeInsets.fromLTRB(
    (size.width * 0.04).clamp(16.0, 64.0),
    (short * 0.02).clamp(8.0, 24.0),
    (size.width * 0.04).clamp(16.0, 64.0),
    (short * 0.035).clamp(12.0, 40.0),
  );
}

/// How many columns a list of [count] rows needs so it still reads: one column until fitting [availableHeight]
/// would shrink the rows (each [rowHeight] tall) below [minScale], then two, then up to [maxColumns].
/// Pure, so the choice is testable without a screen.
int projectorColumns({
  required int count,
  required double availableHeight,
  required double rowHeight,
  double minScale = 0.7,
  int maxColumns = 3,
}) {
  if (count <= 1 || availableHeight <= 0 || rowHeight <= 0) return 1;
  for (var cols = 1; cols < maxColumns; cols++) {
    final rows = (count / cols).ceil();
    if (availableHeight / (rows * rowHeight) >= minScale) return cols;
  }
  return math.min(maxColumns, count);
}
