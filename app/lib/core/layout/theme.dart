import 'package:material_ui/material_ui.dart';

/// App and projector themes (SDD §16.5). Projector mode: ×1.6 text, high contrast, ≥ 56 dp targets,
/// no hover-only affordances.
class AppTheme {
  const AppTheme._();

  static const seed = Color(0xFF1B5E9E);

  /// Bundled CJK glyphs (assets/fonts, SIL OFL). SDD §7.1: the web build never fetches fonts from gstatic,
  /// so Chinese text needs a font shipped with the app. Latin text keeps the platform default; only the
  /// Regular weight ships (≈ 5.7 MB) and bold Chinese is synthesised.
  static const cjkFallback = ['NotoSansTC'];

  static ThemeData light() => ThemeData(
    colorScheme: ColorScheme.fromSeed(seedColor: seed),
    useMaterial3: true,
    fontFamilyFallback: cjkFallback,
  );

  static ThemeData dark() => ThemeData(
    colorScheme: ColorScheme.fromSeed(seedColor: seed, brightness: Brightness.dark),
    useMaterial3: true,
    fontFamilyFallback: cjkFallback,
  );

  static const projectorTextScale = 1.6;
  static const projectorMinTarget = 56.0;

  static ThemeData projector() {
    final scheme = ColorScheme.fromSeed(
      seedColor: seed,
      brightness: Brightness.dark,
      contrastLevel: 1.0,
    ).copyWith(surface: Colors.black, onSurface: Colors.white);
    final button = ButtonStyle(minimumSize: WidgetStateProperty.all(const Size(projectorMinTarget, projectorMinTarget)));
    return ThemeData(
      colorScheme: scheme,
      useMaterial3: true,
      fontFamilyFallback: cjkFallback,
      scaffoldBackgroundColor: Colors.black,
      filledButtonTheme: FilledButtonThemeData(style: button),
      outlinedButtonTheme: OutlinedButtonThemeData(style: button),
      textButtonTheme: TextButtonThemeData(style: button),
      iconButtonTheme: IconButtonThemeData(style: button),
    );
  }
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
        data: mq.copyWith(textScaler: const TextScaler.linear(AppTheme.projectorTextScale)),
        child: child,
      ),
    );
  }
}
