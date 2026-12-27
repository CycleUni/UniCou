import 'package:material_ui/material_ui.dart';

import '../../core/layout/breakpoints.dart';
import '../../l10n/gen/app_localizations.dart';
import '../ui/ui.dart';

/// Something a page can do besides its main action: a button in the page's [ActionBar], or an entry of its "more" menu.
class PageAction {
  const PageAction({
    required this.key,
    required this.label,
    required this.icon,
    required this.onPressed,
    this.section,
    this.destructive = false,
  });

  /// On the button or on the menu entry, wherever it stands.
  final Key key;
  final String label;
  final IconData icon;
  final VoidCallback? onPressed;

  /// The heading it stands under in the menu.
  final String? section;

  /// Cannot be undone: always in the menu, last, in red.
  final bool destructive;
}

/// A page's action buttons: at most one [primary], a few [secondary] ones and a [more] menu.
/// Wide windows: one wrapping row. Phones: the [primary] action over the whole width (with [more] at its end) and the
/// [secondary] ones sharing the next row in equal parts; more than three go two to a row, since a quarter of a phone shrinks
/// a label until nobody can read it. On a page with a head of its own the menu is at the end of that head instead.
class ActionBar extends StatelessWidget {
  const ActionBar({super.key, this.primary, this.secondary = const [], this.more, this.padding = const EdgeInsets.fromLTRB(16, 16, 16, 8)});

  /// The first [inline] of [actions] (most used first) are buttons, the others go into the menu, together by section.
  factory ActionBar.of({
    Key? key,
    Widget? primary,
    required List<PageAction> actions,
    int inline = 2,
    Key? moreKey,
    EdgeInsetsGeometry padding = const EdgeInsets.fromLTRB(16, 16, 16, 8),
  }) {
    final shown = actions.where((a) => !a.destructive).take(inline).toList();
    final rest = [
      for (final a in actions)
        if (!shown.contains(a)) a,
    ];
    return ActionBar(
      key: key,
      primary: primary,
      padding: padding,
      secondary: [for (final a in shown) UButton.secondary(key: a.key, onPressed: a.onPressed, icon: a.icon, label: Text(a.label))],
      more: rest.isEmpty ? null : MoreMenu(key: moreKey, actions: rest),
    );
  }

  final Widget? primary;
  final List<Widget> secondary;
  final Widget? more;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => primary == null && secondary.isEmpty && more == null
      ? const SizedBox.shrink()
      : UKeepClear(
          child: Padding(padding: padding, child: _buttons(context)),
        );

  Widget _buttons(BuildContext context) {
    final primary = this.primary;
    var more = this.more;
    if (!WindowSize.of(context).isCompact) {
      return Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [?primary, ...secondary, ?more]);
    }
    final perRow = secondary.length > 3 ? 2 : secondary.length;
    final head = more != null && UHeadMenu.available(context) ? UHeadMenu(menu: more) : null;
    if (head != null) more = null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ?head,
        if (primary != null)
          Row(
            children: [
              Expanded(
                child: ConstrainedBox(constraints: const BoxConstraints(minHeight: 48), child: primary),
              ),
              if (more != null) ...[const SizedBox(width: 8), more],
            ],
          ),
        for (var start = 0; start < secondary.length; start += perRow) ...[
          if (primary != null || start > 0) const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: UFitRow(
                  // Not under the menu beside it.
                  bleed: primary != null || start > 0 || more == null,
                  children: [for (var i = start; i < start + perRow; i++) i < secondary.length ? secondary[i] : const SizedBox.shrink()],
                ),
              ),
              // Without a primary button the menu ends the first row.
              if (primary == null && start == 0 && more != null) ...[const SizedBox(width: 8), more],
            ],
          ),
        ],
        if (primary == null && secondary.isEmpty && more != null) Align(alignment: AlignmentDirectional.centerEnd, child: more),
      ],
    );
  }
}

/// The "more" menu of a page: [actions] together by section, in the order the sections first appear, the destructive ones last.
class MoreMenu extends StatelessWidget {
  const MoreMenu({super.key, required this.actions});

  final List<PageAction> actions;

  static List<PageAction> arranged(List<PageAction> actions) {
    final plain = actions.where((a) => !a.destructive);
    final sections = {for (final a in plain) a.section};
    return [for (final s in sections) ...plain.where((a) => a.section == s), ...actions.where((a) => a.destructive)];
  }

  @override
  Widget build(BuildContext context) => UMenuButton<VoidCallback>(
    tooltip: AppLocalizations.of(context).actMore,
    onSelected: (run) => run(),
    items: [
      for (final a in arranged(actions))
        UMenuItem(
          key: a.key,
          value: a.onPressed ?? () {},
          enabled: a.onPressed != null,
          icon: a.icon,
          label: a.label,
          section: a.destructive ? null : a.section,
          destructive: a.destructive,
        ),
    ],
  );
}

/// Controls of one kind behind their common name, for a page that hides none of them (the live console).
class ActionGroup extends StatelessWidget {
  const ActionGroup({super.key, required this.label, required this.children});

  final String label;
  final List<Widget> children;

  /// Room for the longest name of the language ("Analysis"), so the groups' controls start on one line.
  static double _labelWidth(BuildContext context) => Localizations.localeOf(context).languageCode == 'zh' ? 56 : 72;

  @override
  Widget build(BuildContext context) {
    if (children.isEmpty) return const SizedBox.shrink();
    final c = context.appColors;
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final name = Semantics(
      header: true,
      child: Text(label, style: Theme.of(context).textTheme.labelLarge?.copyWith(color: c.inkSoft)),
    );
    final controls = Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: children);
    // Large text leaves the controls no room beside the name.
    if (scale > 1.3) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [name, const SizedBox(height: 4), controls]);
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: context.ui.minTarget,
            minWidth: _labelWidth(context) * scale,
            maxWidth: _labelWidth(context) * scale,
          ),
          child: Align(alignment: AlignmentDirectional.centerStart, child: name),
        ),
        const SizedBox(width: 8),
        Expanded(child: controls),
      ],
    );
  }
}
