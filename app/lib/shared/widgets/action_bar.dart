import 'package:material_ui/material_ui.dart';

import '../../core/layout/breakpoints.dart';
import '../ui/keep_clear.dart';

/// A page's action buttons. Wide windows: one wrapping row, as before. Phones: the [primary] action full width
/// and the [secondary] ones sharing the next row in equal parts (wrapping left a ragged second line); more than three go
/// two to a row, since a quarter of a phone shrinks a label until nobody can read it.
class ActionBar extends StatelessWidget {
  const ActionBar({super.key, this.primary, this.secondary = const [], this.padding = const EdgeInsets.fromLTRB(16, 16, 16, 8)});

  final Widget? primary;
  final List<Widget> secondary;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => UKeepClear(child: _buttons(context));

  Widget _buttons(BuildContext context) {
    final compact = WindowSize.of(context).isCompact;
    final primary = this.primary;
    if (!compact) {
      return Padding(
        padding: padding,
        child: Wrap(spacing: 8, runSpacing: 8, children: [?primary, ...secondary]),
      );
    }
    final perRow = secondary.length > 3 ? 2 : secondary.length;
    return Padding(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (primary != null) SizedBox(height: 48, child: primary),
          if (primary != null && secondary.isNotEmpty) const SizedBox(height: 8),
          for (var start = 0; start < secondary.length; start += perRow) ...[
            if (start > 0) const SizedBox(height: 8),
            Row(
              children: [
                for (var i = start; i < start + perRow; i++) ...[
                  if (i > start) const SizedBox(width: 8),
                  Expanded(
                    child: i < secondary.length ? FittedBox(fit: BoxFit.scaleDown, child: secondary[i]) : const SizedBox.shrink(),
                  ),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }
}
