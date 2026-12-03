import 'package:material_ui/material_ui.dart';

import '../../core/layout/breakpoints.dart';

/// A page's action buttons. Wide windows: one wrapping row, as before. Phones: the [primary] action full width
/// and the [secondary] ones sharing the next row in equal parts (wrapping left a ragged second line).
class ActionBar extends StatelessWidget {
  const ActionBar({super.key, this.primary, this.secondary = const [], this.padding = const EdgeInsets.fromLTRB(16, 16, 16, 8)});

  final Widget? primary;
  final List<Widget> secondary;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final compact = WindowSize.of(context).isCompact;
    final primary = this.primary;
    if (!compact) {
      return Padding(
        padding: padding,
        child: Wrap(spacing: 8, runSpacing: 8, children: [?primary, ...secondary]),
      );
    }
    return Padding(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (primary != null) SizedBox(height: 48, child: primary),
          if (primary != null && secondary.isNotEmpty) const SizedBox(height: 8),
          if (secondary.isNotEmpty)
            Row(
              children: [
                for (var i = 0; i < secondary.length; i++) ...[
                  if (i > 0) const SizedBox(width: 8),
                  Expanded(
                    child: FittedBox(fit: BoxFit.scaleDown, child: secondary[i]),
                  ),
                ],
              ],
            ),
        ],
      ),
    );
  }
}
