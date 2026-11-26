import 'package:material_ui/material_ui.dart';

import '../../shared/brand/unicou_mark.dart';
import '../theme/app_colors.dart';
import 'breakpoints.dart';

/// Widest the page area grows on a desktop window; wider monitors get side margins.
const desktopContentMaxWidth = 1440.0;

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
    this.userMenu,
  });

  final List<AdaptiveDestination> destinations;
  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;
  final Widget body;
  final Widget? title;
  final Widget? leading;
  final List<Widget> actions;

  /// Desktop (large windows) only: the signed-in user's menu, in the app bar's actions, or in a slim top
  /// strip above pages that bring their own app bar.
  final Widget? userMenu;

  @override
  Widget build(BuildContext context) {
    final size = WindowSize.of(context);
    final desktop = size == WindowSize.large;
    final menu = desktop ? userMenu : null;
    final appBar = title == null ? null : AppBar(leading: leading, title: title, actions: [...actions, ?menu]);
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
    final large = size == WindowSize.large;
    final Widget nav = large
        ? DesktopSidebar(
            destinations: destinations,
            selectedIndex: selectedIndex,
            onSelected: onDestinationSelected,
            showBrand: title == null,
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
            // Desktop: content is centred and capped so wide monitors do not stretch every page edge to edge.
            Expanded(
              child: large
                  ? Align(
                      alignment: Alignment.topCenter,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: desktopContentMaxWidth),
                        child: menu != null && title == null ? _TitleRowMenu(menu: menu, child: body) : body,
                      ),
                    )
                  : body,
            ),
          ],
        ),
      ),
    );
  }
}

/// Desktop sidebar (large windows): fixed width, flat rows with a hover state and an accent bar on the
/// selected one, the brand on top when the page has no app bar of its own.
class DesktopSidebar extends StatelessWidget {
  const DesktopSidebar({
    super.key,
    required this.destinations,
    required this.selectedIndex,
    required this.onSelected,
    required this.showBrand,
  });

  final List<AdaptiveDestination> destinations;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final bool showBrand;

  static const width = 232.0;

  @override
  Widget build(BuildContext context) {
    final p = context.appColors.palette;
    final text = Theme.of(context).textTheme;
    return Material(
      color: p.paper,
      child: SizedBox(
        width: width,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(12, 16, 12, 16),
          children: [
            if (showBrand)
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 20),
                child: Row(
                  children: [
                    const UniCouMark(size: 32),
                    const SizedBox(width: 10),
                    Text('UniCou', style: text.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
                  ],
                ),
              ),
            for (var i = 0; i < destinations.length; i++)
              SidebarItem(
                key: ValueKey('sidebar-${destinations[i].label}'),
                destination: destinations[i],
                selected: i == selectedIndex,
                onTap: () => onSelected(i),
              ),
          ],
        ),
      ),
    );
  }
}

class SidebarItem extends StatelessWidget {
  const SidebarItem({super.key, required this.destination, required this.selected, required this.onTap});

  final AdaptiveDestination destination;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.appColors.palette;
    final text = Theme.of(context).textTheme;
    final color = selected ? p.accent : p.inkSoft;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Semantics(
        selected: selected,
        button: true,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          hoverColor: p.accentSoft.withValues(alpha: 0.5),
          child: Ink(
            height: 40,
            decoration: BoxDecoration(color: selected ? p.accentSoft : null, borderRadius: BorderRadius.circular(8)),
            child: Row(
              children: [
                Container(
                  width: 3,
                  height: 18,
                  margin: const EdgeInsets.only(left: 2, right: 10),
                  decoration: BoxDecoration(color: selected ? p.accent : null, borderRadius: BorderRadius.circular(2)),
                ),
                IconTheme(
                  data: IconThemeData(color: color, size: 20),
                  child: selected ? destination.selectedIconWidget : destination.iconWidget,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    destination.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.labelLarge?.copyWith(color: color, fontWeight: selected ? FontWeight.w800 : FontWeight.w500),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Desktop pages that bring their own app bar: the user menu sits at the right end of that title row
/// (not in a strip above it). It is laid over the page, and the page's app bar actions are padded by the
/// menu's width so they end just left of it.
class _TitleRowMenu extends StatefulWidget {
  const _TitleRowMenu({required this.menu, required this.child});
  final Widget menu;
  final Widget child;

  @override
  State<_TitleRowMenu> createState() => _TitleRowMenuState();
}

class _TitleRowMenuState extends State<_TitleRowMenu> {
  static const _edge = 16.0;
  final _menuKey = GlobalKey();
  double _menuWidth = 0;

  void _measure(Duration _) {
    if (!mounted) return;
    // Offstage branches of the shell are not laid out: nothing to measure there.
    final box = _menuKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final w = box.size.width;
    if (w != _menuWidth) setState(() => _menuWidth = w);
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback(_measure);
    final theme = Theme.of(context);
    return Stack(
      children: [
        Positioned.fill(
          child: Theme(
            data: theme.copyWith(
              appBarTheme: theme.appBarTheme.copyWith(actionsPadding: EdgeInsetsDirectional.only(end: _menuWidth + _edge)),
            ),
            child: widget.child,
          ),
        ),
        PositionedDirectional(
          key: const ValueKey('desktop-top-bar'),
          top: 0,
          end: _edge,
          height: kToolbarHeight,
          child: Center(
            child: KeyedSubtree(key: _menuKey, child: widget.menu),
          ),
        ),
      ],
    );
  }
}
