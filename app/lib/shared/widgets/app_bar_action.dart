import 'package:material_ui/material_ui.dart';

import '../../core/layout/breakpoints.dart';
import '../ui/ui.dart';

/// A title-bar action that is not a universal symbol (back, close, search, more): on wide windows a quiet
/// button with its text, on phones the icon alone with [label] as its tooltip.
class AppBarAction extends StatelessWidget {
  const AppBarAction({super.key, required this.icon, required this.label, required this.onPressed});

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => WindowSize.of(context).isCompact
      ? UIconButton(icon: icon, tooltip: label, onPressed: onPressed)
      : UButton.quiet(icon: icon, label: Text(label), onPressed: onPressed);
}
