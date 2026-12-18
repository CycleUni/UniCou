import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Pixels to decode an image at for a [logical] extent on this screen (`cacheWidth` / `cacheHeight` of
/// `Image.memory`): without it a 12 MP photo is decoded at full size to fill a 96 px thumbnail. Null (decode as is)
/// when the extent is not a finite, positive number. Capped at [max] so a huge window cannot ask for more.
int? decodePixels(BuildContext context, double logical, {int max = 3840}) {
  if (!logical.isFinite || logical <= 0) return null;
  final px = (logical * MediaQuery.devicePixelRatioOf(context)).ceil();
  return math.min(px, max);
}
