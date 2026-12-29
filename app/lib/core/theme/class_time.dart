import 'package:material_ui/material_ui.dart';

import 'app_theme.dart';
import 'system_bars.dart';
import 'tokens.dart';

/// The page while the class does something together: paper turns to ink ([AppTokens.classTime]) for everything below, the
/// page's own bars and the system's included, and back when it is over. The tree keeps its shape, so nothing below loses its
/// state when it turns.
class ClassTime extends StatelessWidget {
  const ClassTime({super.key, this.on = true, required this.child});

  final bool on;
  final Widget child;

  /// As [Theme.of] gives the page's own: only two localised themes can be faded into each other.
  static ThemeData _localised(BuildContext context) {
    final theme = AppTheme.classTime();
    final script = Localizations.of<MaterialLocalizations>(context, MaterialLocalizations)?.scriptCategory ?? ScriptCategory.englishLike;
    return ThemeData.localize(theme, theme.typography.geometryThemeFor(script));
  }

  @override
  Widget build(BuildContext context) => AnimatedTheme(
    data: on ? _localised(context) : Theme.of(context),
    duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : AppMotion.slow,
    curve: AppMotion.curve,
    child: SystemBars(child: child),
  );
}
