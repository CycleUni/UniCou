import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';

/// The item after [index] when stepping by [delta] through [count] items; `null` (all items, console only)
/// steps to the first or the last. Stops at the ends.
int stepItem(int? index, int delta, int count) {
  if (count <= 0) return 0;
  if (index == null) return delta > 0 ? 0 : count - 1;
  return (index + delta).clamp(0, count - 1);
}

/// ← / → step through a set's or an exam's items (SDD §22.25). Wraps the console or the projector; the
/// focus node is autofocused so the keys work without clicking first.
class ItemKeys extends StatelessWidget {
  const ItemKeys({super.key, required this.enabled, required this.onStep, required this.child});
  final bool enabled;
  final ValueChanged<int> onStep;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!enabled) return child;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () => onStep(-1),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () => onStep(1),
      },
      child: Focus(autofocus: true, child: child),
    );
  }
}

/// Previous / next and a row of item numbers for a set or an exam (SDD §22.25). [index] `null` = every item
/// at once (only when [allowAll], the console). [large] is the projector's version: bigger targets and the
/// "item n of N" label.
class ItemNavigator extends StatelessWidget {
  const ItemNavigator({
    super.key,
    required this.count,
    required this.index,
    required this.onChanged,
    this.allowAll = false,
    this.large = false,
  });

  final int count;
  final int? index;
  final ValueChanged<int?> onChanged;
  final bool allowAll;
  final bool large;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final i = index;
    final atStart = i == 0 || (i == null && !allowAll);
    final atEnd = i == count - 1;
    final numbers = ListView(
      key: const ValueKey('item-nav-numbers'),
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      children: [
        if (allowAll)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Center(
              child: UChip(
                key: const ValueKey('item-nav-all'),
                label: l10n.liveItemAll,
                selected: i == null,
                showCheck: false,
                onSelected: (_) => onChanged(null),
              ),
            ),
          ),
        for (var k = 0; k < count; k++)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Center(
              child: Semantics(
                label: l10n.actItemNo(k + 1),
                excludeSemantics: true,
                child: UChip(
                  key: ValueKey('item-nav-$k'),
                  label: '${k + 1}',
                  selected: i == k,
                  showCheck: false,
                  onSelected: (_) => onChanged(k),
                ),
              ),
            ),
          ),
      ],
    );
    return Row(
      key: const ValueKey('item-nav'),
      children: [
        UIconButton(
          key: const ValueKey('item-nav-prev'),
          tooltip: l10n.liveItemPrev,
          icon: AppIcons.chevronLeft,
          size: large ? 40 : 24,
          onPressed: atStart || count < 2 ? null : () => onChanged(stepItem(i, -1, count)),
        ),
        if (large && i != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(
              l10n.liveItemOf(i + 1, count),
              key: const ValueKey('item-nav-label'),
              style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
        Expanded(
          child: SizedBox(height: large ? 64 : 48, child: numbers),
        ),
        UIconButton(
          key: const ValueKey('item-nav-next'),
          tooltip: l10n.liveItemNext,
          icon: AppIcons.chevronRight,
          size: large ? 40 : 24,
          onPressed: atEnd || count < 2 ? null : () => onChanged(stepItem(i, 1, count)),
        ),
      ],
    );
  }
}
