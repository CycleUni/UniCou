import 'package:material_ui/material_ui.dart';

import 'app_colors.dart';
import 'component_themes.dart';
import 'projector_scale.dart';
import 'tokens.dart';
import 'typography.dart';

/// App and projector themes (SDD §16.5). Projector mode: ×1.6 text, high contrast, ≥ 56 dp targets,
/// no hover-only affordances.
class AppTheme {
  const AppTheme._();

  /// Blue ink (light). Kept for code that wants a seed colour.
  static const seed = Color(0xFF264A7A);

  static const cjkFallback = AppTypography.cjkFallback;

  static ColorScheme _scheme(AppPalette p, AppColors c, Brightness b) {
    return ColorScheme(
      brightness: b,
      primary: p.accent,
      onPrimary: p.onAccent,
      primaryContainer: p.accentSoft,
      onPrimaryContainer: p.accentInk,
      secondary: p.inkSoft,
      onSecondary: p.card,
      secondaryContainer: p.accentSoft,
      onSecondaryContainer: p.ink,
      tertiary: p.brick,
      onTertiary: p.card,
      tertiaryContainer: p.brickSoft,
      onTertiaryContainer: p.onBrickSoft,
      error: c.danger,
      onError: b == Brightness.dark ? p.paper : Colors.white,
      errorContainer: c.dangerContainer,
      onErrorContainer: c.onDangerContainer,
      surface: p.card,
      onSurface: p.ink,
      onSurfaceVariant: p.inkSoft,
      surfaceDim: p.paper,
      surfaceBright: p.card,
      surfaceContainerLowest: p.card,
      surfaceContainerLow: p.card,
      surfaceContainer: p.card,
      surfaceContainerHigh: p.raised,
      surfaceContainerHighest: p.paper, // inset "alt fill" (skeletons, tracks)
      outline: p.lineStrong,
      outlineVariant: p.line,
      shadow: Colors.transparent,
      scrim: Colors.black,
      inverseSurface: p.inverse,
      onInverseSurface: p.onInverse,
      inversePrimary: p.accent,
      surfaceTint: Colors.transparent,
    );
  }

  static ThemeData _build(AppPalette p, Brightness b, {double lineWidth = 1, double? minTarget}) {
    final c = AppColors.forPalette(p);
    final text = AppTypography.textTheme(p);
    final base = ThemeData(
      colorScheme: _scheme(p, c, b),
      useMaterial3: true,
      fontFamily: AppTypography.debugSans,
      fontFamilyFallback: cjkFallback,
      visualDensity: VisualDensity.standard,
    );
    return applyComponentThemes(base, p, c, text, lineWidth: lineWidth, minTarget: minTarget);
  }

  static ThemeData light() => _build(AppTokens.light, Brightness.light);

  static ThemeData dark() => _build(AppTokens.dark, Brightness.dark);

  /// Ink ground for what the class does together (ClassTime), in the light and the dark appearance alike.
  static ThemeData classTime() => _classTime;
  static final _classTime = _build(AppTokens.classTime, Brightness.dark);

  static const projectorMinTarget = 56.0;

  static ThemeData projector() => _build(AppTokens.projector, Brightness.dark, lineWidth: 2, minTarget: projectorMinTarget);
}

/// Wraps a subtree in projector mode: theme + enlarged text, regardless of breakpoint.
class ProjectorMode extends StatelessWidget {
  const ProjectorMode({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    return Theme(
      data: AppTheme.projector(),
      child: MediaQuery(
        // Sized from the screen's short side (projector_scale.dart), not a fixed 1.6.
        data: mq.copyWith(textScaler: TextScaler.linear(projectorTextScaleFor(mq.size))),
        child: child,
      ),
    );
  }
}
