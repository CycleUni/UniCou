import 'package:material_ui/material_ui.dart';

import '../theme/app_colors.dart';
import 'breakpoints.dart';

class AdaptiveDestination {
  const AdaptiveDestination({required this.icon, required this.label, this.selectedIcon, this.badge, this.dot = false});

  final IconData icon;
  final IconData? selectedIcon;
  final String label;

  /// Count badge on the icon (e.g. unread announcements); null or 0 = none.
  final int? badge;

  /// A plain dot without a number (e.g. attendance open and not signed yet); a count badge wins.
  final bool dot;

  Widget get iconWidget => _badged(icon);
  Widget get selectedIconWidget => _badged(selectedIcon ?? icon);

  Widget _badged(IconData i) {
    final n = badge ?? 0;
    if (n <= 0) return dot ? Badge(key: ValueKey('nav-dot-$label'), child: Icon(i)) : Icon(i);
    return Badge(key: ValueKey('nav-badge-$label'), label: Text(n > 99 ? '99+' : '$n'), child: Icon(i));
  }
}

/// Navigation that follows the window size (SDD §16.5):
/// compact → bottom NavigationBar; medium → NavigationRail; expanded → extended rail; large → permanent drawer.
class AdaptiveScaffold extends StatelessWidget {
  const AdaptiveScaffold({
    super.key,
    required this.destinations,
    required this.selectedIndex,
    required this.onDestinationSelected,
    required this.body,
    this.title,
    this.leading,
    this.actions = const [],
  });

  final List<AdaptiveDestination> destinations;
  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;
  final Widget body;
  final Widget? title;
  final Widget? leading;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final size = WindowSize.of(context);
    final appBar = title == null ? null : AppBar(leading: leading, title: title, actions: actions);
    if (size.isCompact || destinations.length < 2) {
      return Scaffold(
        appBar: appBar,
        body: SafeArea(child: body),
        bottomNavigationBar: destinations.length < 2
            ? null
            // 1px lineStrong on top replaces the shadow (the NavigationBar theme has no border).
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Divider(color: context.appColors.lineStrong),
                  NavigationBar(
                    selectedIndex: selectedIndex,
                    onDestinationSelected: onDestinationSelected,
                    labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
                    destinations: [
                      for (final d in destinations)
                        NavigationDestination(icon: d.iconWidget, selectedIcon: d.selectedIconWidget, label: d.label),
                    ],
                  ),
                ],
              ),
      );
    }
    final Widget nav = size == WindowSize.large
        ? NavigationDrawer(
            selectedIndex: selectedIndex,
            onDestinationSelected: onDestinationSelected,
            children: [
              const SizedBox(height: 12),
              for (final d in destinations)
                NavigationDrawerDestination(icon: d.iconWidget, selectedIcon: d.selectedIconWidget, label: Text(d.label)),
            ],
          )
        : NavigationRail(
            selectedIndex: selectedIndex,
            onDestinationSelected: onDestinationSelected,
            extended: size == WindowSize.expanded,
            labelType: size == WindowSize.expanded ? NavigationRailLabelType.none : NavigationRailLabelType.all,
            destinations: [
              for (final d in destinations)
                NavigationRailDestination(icon: d.iconWidget, selectedIcon: d.selectedIconWidget, label: Text(d.label)),
            ],
          );
    return Scaffold(
      appBar: appBar,
      body: SafeArea(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            nav,
            VerticalDivider(width: 1, color: context.appColors.lineStrong),
            Expanded(child: body),
          ],
        ),
      ),
    );
  }
}
