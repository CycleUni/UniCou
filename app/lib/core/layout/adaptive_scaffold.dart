import 'package:material_ui/material_ui.dart';

import 'breakpoints.dart';

class AdaptiveDestination {
  const AdaptiveDestination({required this.icon, required this.label, this.selectedIcon});

  final IconData icon;
  final IconData? selectedIcon;
  final String label;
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
            : NavigationBar(
                selectedIndex: selectedIndex,
                onDestinationSelected: onDestinationSelected,
                destinations: [
                  for (final d in destinations)
                    NavigationDestination(icon: Icon(d.icon), selectedIcon: Icon(d.selectedIcon ?? d.icon), label: d.label),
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
                NavigationDrawerDestination(icon: Icon(d.icon), selectedIcon: Icon(d.selectedIcon ?? d.icon), label: Text(d.label)),
            ],
          )
        : NavigationRail(
            selectedIndex: selectedIndex,
            onDestinationSelected: onDestinationSelected,
            extended: size == WindowSize.expanded,
            labelType: size == WindowSize.expanded ? NavigationRailLabelType.none : NavigationRailLabelType.all,
            destinations: [
              for (final d in destinations)
                NavigationRailDestination(icon: Icon(d.icon), selectedIcon: Icon(d.selectedIcon ?? d.icon), label: Text(d.label)),
            ],
          );
    return Scaffold(
      appBar: appBar,
      body: SafeArea(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            nav,
            const VerticalDivider(width: 1),
            Expanded(child: body),
          ],
        ),
      ),
    );
  }
}
