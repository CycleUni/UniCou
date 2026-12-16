import 'package:material_ui/material_ui.dart';

import '../../shared/brand/unicou_mark.dart';
import '../../shared/ui/ui.dart';
import '../theme/tokens.dart';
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

  /// The label with this destination's badge, for the text-only [UContents] strip.
  Widget labelWidget(TextStyle style) {
    final t = Text(label, maxLines: 1, style: style);
    final n = badge ?? 0;
    if (n <= 0) return dot ? UBadge(key: ValueKey('nav-dot-$label'), dot: true, inline: true, child: t) : t;
    return UBadge(key: ValueKey('nav-badge-$label'), count: n, inline: true, child: t);
  }

  Widget _badged(IconData i) {
    final n = badge ?? 0;
    if (n <= 0) return dot ? UBadge(key: ValueKey('nav-dot-$label'), dot: true, child: Icon(i)) : Icon(i);
    return UBadge(key: ValueKey('nav-badge-$label'), count: n, child: Icon(i));
  }
}

/// Navigation that follows the window size (SDD §16.5):
/// compact → bottom bar ([UNavBar]); medium → icon rail ([URail]); expanded → labelled rail; large → permanent sidebar.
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
    this.contentsOnCompact = false,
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

  /// Phones: the destinations are this page's own sections (a course's tabs), shown as a contents strip
  /// under the title ([UContents]) instead of a bottom bar, which stays the app's own navigation.
  final bool contentsOnCompact;

  @override
  Widget build(BuildContext context) {
    final size = WindowSize.of(context);
    final desktop = size == WindowSize.large;
    final menu = desktop ? userMenu : null;
    final contents = size.isCompact && contentsOnCompact && destinations.length >= 2;
    if (size.isCompact || destinations.length < 2) {
      return UPage(
        title: title,
        leading: leading,
        // No title: the shell has no head of its own (its pages bring theirs; the desktop menu is laid over them).
        actions: title == null ? const [] : [...actions, ?menu],
        headerBottom: contents
            ? UContents(destinations: destinations, selectedIndex: selectedIndex, onSelected: onDestinationSelected)
            : null,
        body: SafeArea(top: title == null, child: body),
        bottomBar: destinations.length < 2 || contents
            ? null
            : UNavBar(destinations: destinations, selectedIndex: selectedIndex, onSelected: onDestinationSelected),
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
        : URail(
            destinations: destinations,
            selectedIndex: selectedIndex,
            onSelected: onDestinationSelected,
            extended: size == WindowSize.expanded,
          );
    return UPage(
      title: title,
      leading: leading,
      actions: title == null ? const [] : [...actions, ?menu],
      body: SafeArea(
        top: title == null,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            nav,
            Container(width: context.ui.lineWidth, color: context.appColors.lineStrong),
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
    return ColoredBox(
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
      child: UTappable(
        onTap: onTap,
        selected: selected,
        builder: (context, st) {
          final hover = st.contains(WidgetState.hovered) || st.contains(WidgetState.focused) || st.contains(WidgetState.pressed);
          return Container(
            height: 40,
            // An index entry, not a pill: the selected one is marked by the ink bar and bold ink-blue text.
            decoration: BoxDecoration(
              color: hover && !selected ? p.accentSoft.withValues(alpha: 0.5) : null,
              borderRadius: BorderRadius.circular(AppRadius.tag),
            ),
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
          );
        },
      ),
    );
  }
}

/// Phone navigation: a full-width bar on the bottom edge, the page's paper under a 1px [AppPalette.lineStrong]
/// top rule (tokens.dart: no shadows, no pills). Small icon over the label; the selected one is ink-blue and bold
/// with a 2px ink-blue rule along its top edge, the same mark as the selected entry of [UContents].
class UNavBar extends StatelessWidget {
  const UNavBar({super.key, required this.destinations, required this.selectedIndex, required this.onSelected});

  final List<AdaptiveDestination> destinations;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  /// Height of the bar above the home indicator.
  static const height = 56.0;

  @override
  Widget build(BuildContext context) {
    final p = context.appColors.palette;
    final text = Theme.of(context).textTheme;
    final lw = context.ui.lineWidth;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: p.paper,
        border: Border(
          top: BorderSide(color: p.lineStrong, width: lw),
        ),
      ),
      child: SafeArea(
        top: false,
        // Labels grow with the text size only so far (like the platform bars): the bar keeps its height.
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.3,
          child: SizedBox(
            height: height,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < destinations.length; i++)
                  Expanded(
                    child: UTappable(
                      key: ValueKey('nav-${destinations[i].label}'),
                      onTap: () => onSelected(i),
                      selected: i == selectedIndex,
                      semanticLabel: destinations[i].label,
                      excludeChildSemantics: true,
                      builder: (context, st) {
                        final on = i == selectedIndex;
                        final pressed = st.contains(WidgetState.pressed);
                        final color = on ? p.accent : (pressed ? p.ink : p.inkSoft);
                        return DecoratedBox(
                          decoration: BoxDecoration(
                            border: Border(top: BorderSide(color: on ? p.accent : Colors.transparent, width: 2)),
                          ),
                          child: Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconTheme(
                                  data: IconThemeData(color: color, size: 20),
                                  child: on ? destinations[i].selectedIconWidget : destinations[i].iconWidget,
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  destinations[i].label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: text.labelSmall!.copyWith(
                                    fontSize: 12,
                                    color: color,
                                    fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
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

/// A page's own sections as a line of text under its title (a table of contents): scrolls sideways when it
/// does not fit, the selected entry ink-blue and underlined. Phones use it for a course's tabs. An edge that has
/// more entries beyond it fades out, and the selected entry scrolls into view when it changes.
class UContents extends StatefulWidget implements PreferredSizeWidget {
  const UContents({super.key, required this.destinations, required this.selectedIndex, required this.onSelected});

  final List<AdaptiveDestination> destinations;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  static const height = 48.0;

  /// Width of the fade on an edge with more entries beyond it.
  static const fade = 16.0;

  @override
  Size get preferredSize => const Size.fromHeight(height);

  @override
  State<UContents> createState() => _UContentsState();
}

class _UContentsState extends State<UContents> {
  final _scroll = ScrollController();
  final _keys = <int, GlobalKey>{};
  var _more = (start: false, end: false);

  GlobalKey _key(int i) => _keys.putIfAbsent(i, GlobalKey.new);

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_measure);
    WidgetsBinding.instance.addPostFrameCallback((_) => _reveal(animate: false));
  }

  @override
  void didUpdateWidget(UContents old) {
    super.didUpdateWidget(old);
    if (old.selectedIndex != widget.selectedIndex) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _reveal(animate: true));
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _reveal({required bool animate}) {
    if (!mounted) return;
    final target = _keys[widget.selectedIndex]?.currentContext;
    final box = target?.findRenderObject();
    // Not laid out while its route is offstage (a page under the one on top): nothing to reveal yet.
    if (target != null && box is RenderBox && box.attached && box.hasSize) {
      Scrollable.ensureVisible(
        target,
        alignment: 0.5,
        duration: animate && !MediaQuery.disableAnimationsOf(context) ? const Duration(milliseconds: 200) : Duration.zero,
      );
    }
    _measure();
  }

  void _measure() {
    if (!_scroll.hasClients || !_scroll.position.hasContentDimensions) return;
    final pos = _scroll.position;
    final more = (start: pos.pixels > pos.minScrollExtent + 1, end: pos.pixels < pos.maxScrollExtent - 1);
    if (more != _more) setState(() => _more = more);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.appColors.palette;
    final text = Theme.of(context).textTheme;
    final destinations = widget.destinations;
    Widget strip = NotificationListener<ScrollMetricsNotification>(
      onNotification: (_) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
        return false;
      },
      // Every entry is built (a handful of tabs), so the selected one can always be scrolled to.
      child: SingleChildScrollView(
        controller: _scroll,
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < destinations.length; i++)
              UTappable(
                key: ValueKey('nav-${destinations[i].label}'),
                onTap: () => widget.onSelected(i),
                selected: i == widget.selectedIndex,
                semanticLabel: destinations[i].label,
                excludeChildSemantics: true,
                builder: (context, st) {
                  final on = i == widget.selectedIndex;
                  final hover = st.contains(WidgetState.hovered) || st.contains(WidgetState.focused) || st.contains(WidgetState.pressed);
                  return ConstrainedBox(
                    key: _key(i),
                    constraints: BoxConstraints(minWidth: context.ui.minTarget),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        border: Border(bottom: BorderSide(color: on ? p.accent : Colors.transparent, width: 2)),
                      ),
                      child: destinations[i].labelWidget(
                        text.labelLarge!.copyWith(
                          color: on ? p.accent : (hover ? p.ink : p.inkSoft),
                          fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                        ),
                      ),
                    ),
                  );
                },
              ),
          ],
        ),
      ),
    );
    // A mask, not a painted gradient: the entries themselves thin out towards an edge that has more. Always in the
    // tree (opaque when nothing is hidden), so the list keeps its scroll position when the fade comes and goes.
    strip = ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (r) {
        final f = (UContents.fade / r.width).clamp(0.0, 0.5);
        return LinearGradient(
          colors: [
            _more.start ? Colors.transparent : Colors.black,
            Colors.black,
            Colors.black,
            _more.end ? Colors.transparent : Colors.black,
          ],
          stops: [0, f, 1 - f, 1],
        ).createShader(r);
      },
      child: strip,
    );
    return SizedBox(
      height: UContents.height,
      child: MediaQuery.withClampedTextScaling(maxScaleFactor: 1.3, child: strip),
    );
  }
}

/// Tablet navigation: a rail of icon-over-label slots ([extended]: icon beside label, wider).
class URail extends StatelessWidget {
  const URail({super.key, required this.destinations, required this.selectedIndex, required this.onSelected, this.extended = false});

  final List<AdaptiveDestination> destinations;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final bool extended;

  @override
  Widget build(BuildContext context) {
    final p = context.appColors.palette;
    final text = Theme.of(context).textTheme;
    if (extended) {
      return ColoredBox(
        color: p.paper,
        child: SizedBox(
          width: 200,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(12, 16, 12, 16),
            children: [
              for (var i = 0; i < destinations.length; i++)
                SidebarItem(
                  key: ValueKey('rail-${destinations[i].label}'),
                  destination: destinations[i],
                  selected: i == selectedIndex,
                  onTap: () => onSelected(i),
                ),
            ],
          ),
        ),
      );
    }
    return ColoredBox(
      color: p.paper,
      child: SizedBox(
        width: 80,
        child: ListView(
          padding: const EdgeInsets.symmetric(vertical: 12),
          children: [
            for (var i = 0; i < destinations.length; i++)
              UTappable(
                key: ValueKey('rail-${destinations[i].label}'),
                onTap: () => onSelected(i),
                selected: i == selectedIndex,
                semanticLabel: destinations[i].label,
                excludeChildSemantics: true,
                builder: (context, st) {
                  final on = i == selectedIndex;
                  final hover = st.contains(WidgetState.hovered) || st.contains(WidgetState.focused);
                  final color = on ? p.accent : (hover ? p.ink : p.inkSoft);
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Column(
                      children: [
                        // No pill behind the icon: hover darkens it, the selected one is ink-blue with a bar on
                        // the page side.
                        Container(
                          width: 80,
                          height: 30,
                          decoration: BoxDecoration(
                            border: Border(right: BorderSide(color: on ? p.accent : Colors.transparent, width: 3)),
                          ),
                          child: IconTheme(
                            data: IconThemeData(color: color, size: 22),
                            child: Center(child: on ? destinations[i].selectedIconWidget : destinations[i].iconWidget),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: Text(
                            destinations[i].label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: text.labelSmall!.copyWith(color: color, fontWeight: on ? FontWeight.w700 : FontWeight.w500),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
          ],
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
