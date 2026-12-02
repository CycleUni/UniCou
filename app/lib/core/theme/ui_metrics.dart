import 'dart:ui' show lerpDouble;

import 'package:material_ui/material_ui.dart';

/// Sizes the UniCou component library (lib/shared/ui) reads: the structural line width (1, or 2 in projector
/// mode) and the minimum touch target (48, or 56 in projector mode).
@immutable
class UiMetrics extends ThemeExtension<UiMetrics> {
  const UiMetrics({this.lineWidth = 1, this.minTarget = 48});

  final double lineWidth;
  final double minTarget;

  @override
  UiMetrics copyWith({double? lineWidth, double? minTarget}) =>
      UiMetrics(lineWidth: lineWidth ?? this.lineWidth, minTarget: minTarget ?? this.minTarget);

  @override
  UiMetrics lerp(UiMetrics? other, double t) => other == null
      ? this
      : UiMetrics(
          lineWidth: lerpDouble(lineWidth, other.lineWidth, t) ?? lineWidth,
          minTarget: lerpDouble(minTarget, other.minTarget, t) ?? minTarget,
        );
}

extension UiMetricsContext on BuildContext {
  UiMetrics get ui => Theme.of(this).extension<UiMetrics>() ?? const UiMetrics();
}
