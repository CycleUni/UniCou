import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../shared/brand/unicou_mark.dart';
import '../../shared/ui/ui.dart';
import 'breakpoints.dart';
import 'nav_shortcuts.dart';

/// Widest the page area grows on a desktop window; wider monitors get side margins.
const desktopContentMaxWidth = 1440.0;

class AdaptiveDestination {
  const AdaptiveDestination({required this.icon, required this.label, this.selectedIcon, this.badge, this.dot = false, this.dotColor});

  final IconData icon;
  final IconData? selectedIcon;
  final String label;

  /// Count badge on the icon (e.g. unread announcements); null or 0 = none.
  final int? badge;

  /// A plain dot without a number (e.g. attendance open and not signed yet); a count badge wins.
  final bool dot;

  /// The dot's color; brick unless set (the notification dot is accent).
  final Color? dotColor;

  Widget get iconWidget => _badged(icon);
  Widget get selectedIconWidget => _badged(selectedIcon ?? icon);

  /// The label with this destination's badge, for the text-only [UContents] strip.
  Widget labelWidget(TextStyle style) {
    final t = Text(label, maxLines: 1, style: style);
    final n = badge ?? 0;
    if (n <= 0) return dot ? UBadge(key: ValueKey('nav-dot-$label'), dot: true, inline: true, color: dotColor, child: t) : t;
    return UBadge(key: ValueKey('nav-badge-$label'), count: n, inline: true, child: t);
  }

  Widget _badged(IconData i) {
    final n = badge ?? 0;
    if (n <= 0) return dot ? UBadge(key: ValueKey('nav-dot-$label'), dot: true, color: dotColor, child: Icon(i)) : Icon(i);
    return UBadge(key: ValueKey('nav-badge-$label'), count: n, child: Icon(i));
  }
}

/// Navigation chrome is controls, not content: its labels never join a text selection (no I-beam cursor;
/// UTappable's click cursor shows instead), so drag-selecting page text across the bar, rail, sidebar or
/// contents strip cannot pick up destination labels. Every navigation component below wraps its root in
/// this; page content stays selectable under the root SelectionArea.
Widget _navChrome(Widget child) => SelectionContainer.disabled(child: child);

/// Navigation that follows the window size (SDD §16.5):
/// compact → bottom bar ([UNavBar]); medium → icon rail ([URail]); expanded → the same, labelled from
/// [WindowSize.labelledRailMinWidth]; large → permanent sidebar.
class AdaptiveScaffold extends StatefulWidget {
  const AdaptiveScaffold({
    super.key,
    required this.destinations,
    required this.selectedIndex,
    required this.onDestinationSelected,
    required this.body,
    this.title,
    this.documentTitle,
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

  /// The browser tab's name where [title] is more than a text.
  final String? documentTitle;
  final Widget? leading;
  final List<Widget> actions;

  /// Desktop (large windows) only: the signed-in user's menu, at the end of this page's own head ([title]). Pages that
  /// bring their own head get theirs from [UHeadEnd].
  final Widget? userMenu;

  /// Phones: the destinations are this page's own sections (a course's tabs), shown as a contents strip
  /// under the title ([UContents]) instead of a bottom bar, which stays the app's own navigation.
  final bool contentsOnCompact;

  @override
  State<AdaptiveScaffold> createState() => _AdaptiveScaffoldState();
}

class _AdaptiveScaffoldState extends State<AdaptiveScaffold> {
  /// The page moves in the tree when the navigation changes sides (fold, rotation, resize) and keeps its state.
  final _body = GlobalKey();

  @override
  Widget build(BuildContext context) =>
      NavShortcuts(count: widget.destinations.length, onSelected: widget.onDestinationSelected, child: _frame(context));

  Widget _frame(BuildContext context) {
    final AdaptiveScaffold(
      :destinations,
      :selectedIndex,
      :onDestinationSelected,
      :title,
      :leading,
      :actions,
      :userMenu,
      :contentsOnCompact,
    ) = widget;
    final body = KeyedSubtree(key: _body, child: widget.body);
    final size = WindowSize.of(context);
    final desktop = size == WindowSize.large;
    final menu = desktop ? userMenu : null;
    final contents = size.isCompact && contentsOnCompact && destinations.length >= 2;
    if (size.isCompact || destinations.length < 2) {
      final bar = destinations.length >= 2 && !contents;
      final page = UPage(
        documentTitle: widget.documentTitle,
        title: title,
        leading: leading,
        // No title: the shell has no head of its own (its pages bring theirs).
        actions: title == null ? const [] : [...actions, ?menu],
        headerBottom: contents
            ? UContents(destinations: destinations, selectedIndex: selectedIndex, onSelected: onDestinationSelected)
            : null,
        // Under the bar the pages reach the screen's edge; how much of it the bar covers is their bottom padding.
        body: SafeArea(
          top: title == null,
          bottom: !bar,
          child: bar ? _UnderBar(covered: UNavBar.extent(context) - MediaQuery.viewInsetsOf(context).bottom, child: body) : body,
        ),
      );
      if (!bar) return page;
      // Not Scaffold.extendBody: that builds the pages only once they are laid out, so a page below a link's full-screen one
      // would not exist until the way back. Outside the page's scaffold, the keyboard covers the bar instead of lifting it.
      return Stack(
        fit: StackFit.expand,
        children: [
          page,
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: UNavBar(destinations: destinations, selectedIndex: selectedIndex, onSelected: onDestinationSelected),
          ),
        ],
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
            extended: MediaQuery.sizeOf(context).width >= WindowSize.labelledRailMinWidth,
          );
    return UPage(
      documentTitle: widget.documentTitle,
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
                        child: body,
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
    return _navChrome(
      ColoredBox(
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
                      // The wordmark keeps its serif face, independent of the sans title ladder:
                      // it used to borrow titleLarge, so retitling that rung silently rebranded it.
                      // Large text: the wordmark fills the sidebar and no more.
                      Flexible(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            'UniCou',
                            style: AppTypography.serifStyle(18, p.ink, height: 1.35).copyWith(fontWeight: FontWeight.w800),
                          ),
                        ),
                      ),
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
    return _navChrome(
      Padding(
        padding: const EdgeInsets.only(bottom: 2),
        child: UTappable(
          onTap: onTap,
          selected: selected,
          builder: (context, st) {
            final pressed = st.contains(WidgetState.pressed);
            final hover = st.contains(WidgetState.hovered) || st.contains(WidgetState.focused) || pressed;
            final base = hover ? p.accentSoft.withValues(alpha: selected ? 0.35 : 0.5) : Colors.transparent;
            return Container(
              height: context.ui.minTarget,
              // An index entry, not a pill: the selected one is marked by the ink bar and bold ink-blue text.
              // Pressed deepens the ground one step; focus takes the inset accent frame (D43).
              decoration: BoxDecoration(
                color: pressed ? uPressedGround(base, p.ink) : base,
                borderRadius: BorderRadius.circular(AppRadius.tag),
                border: st.contains(WidgetState.focused) ? Border.all(color: p.accent, width: context.ui.lineWidth * 2) : null,
              ),
              child: Row(
                children: [
                  Container(
                    width: context.ui.lineWidth + 2,
                    height: 18,
                    margin: const EdgeInsets.only(left: 2, right: 10),
                    decoration: BoxDecoration(color: selected ? p.accent : null, borderRadius: BorderRadius.circular(2)),
                  ),
                  IconTheme(
                    data: IconThemeData(color: color, size: AppIconSize.md),
                    child: selected ? destination.selectedIconWidget : destination.iconWidget,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      destination.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: selected ? text.labelLarge?.extraStrong(color) : text.labelLarge?.medium(color),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

/// The pages below the floating bar: the part of them it covers is the bottom of their `MediaQuery` padding.
class _UnderBar extends StatelessWidget {
  const _UnderBar({required this.covered, required this.child});
  final double covered;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    return MediaQuery(
      data: media.copyWith(padding: media.padding.copyWith(bottom: math.max(media.padding.bottom, covered))),
      child: child,
    );
  }
}

/// Phone navigation: a floating capsule above the bottom edge (the owner's preferred form for the phone
/// bar; the rail and sidebar keep the flat Handout treatment). The capsule sits on the raised surface with a
/// hairline border and a soft shadow so it reads as floating over the page in both themes. Small icon over
/// the label; the selected destination gets an ink-blue tint pill behind it, bold ink-blue text and the
/// filled icon, so selection never rests on color alone. Pages scroll on behind the capsule:
/// its full height (capsule plus margins plus safe area) is the bottom of their `MediaQuery` padding, which each
/// scrolling page adds after its last item, so nothing ends up hidden underneath it.
class UNavBar extends StatelessWidget {
  const UNavBar({super.key, required this.destinations, required this.selectedIndex, required this.onSelected});

  final List<AdaptiveDestination> destinations;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  /// Height of the capsule itself; the slot adds [margin] around it and the safe area below.
  static const height = 64.0;

  /// Gap between the capsule and the screen edges (for the bottom one see [bottomGap]).
  static const margin = EdgeInsets.fromLTRB(16, 8, 16, 12);

  /// How much of the bottom of the screen the bar takes.
  static double extent(BuildContext context) => margin.top + height + bottomGap(context);

  /// Below the capsule: the margin above the safe area. On iOS that floats too high, since the home indicator fills only the
  /// lowest part of its area: there the capsule sinks into the area, clear of the indicator itself.
  static double bottomGap(BuildContext context) {
    final inset = MediaQuery.paddingOf(context).bottom;
    if (inset == 0 || Theme.of(context).platform != TargetPlatform.iOS) return inset + margin.bottom;
    return math.max(margin.left, inset - 12);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.appColors.palette;
    final text = Theme.of(context).textTheme;
    final lw = context.ui.lineWidth;
    return _navChrome(
      SafeArea(
        top: false,
        bottom: false,
        child: Padding(
          padding: margin.copyWith(bottom: bottomGap(context)),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: p.raised,
              borderRadius: BorderRadius.circular(height / 2),
              border: Border.all(color: p.line, width: lw),
              boxShadow: [BoxShadow(color: p.ink.withValues(alpha: 0.10), blurRadius: 16, offset: const Offset(0, 4))],
            ),
            // Labels grow with the text size only so far (like the platform bars): the capsule keeps its height.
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
                            final focused = st.contains(WidgetState.focused);
                            final color = on ? p.accent : (pressed || focused ? p.ink : p.inkSoft);
                            // The selected destination's pill: tint ground plus bold text and the filled icon.
                            // Focus draws the same pill as an accent outline; pressed deepens the ground.
                            final ground = on || focused || st.contains(WidgetState.hovered) ? p.accentSoft : null;
                            return Padding(
                              padding: const EdgeInsets.all(4),
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: pressed ? uPressedGround(p.accentSoft, p.ink) : ground,
                                  borderRadius: BorderRadius.circular(height / 2),
                                  border: Border.all(color: focused ? p.accent : Colors.transparent, width: context.ui.lineWidth * 2),
                                ),
                                child: Center(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      IconTheme(
                                        data: IconThemeData(color: color, size: AppIconSize.md),
                                        child: on ? destinations[i].selectedIconWidget : destinations[i].iconWidget,
                                      ),
                                      const SizedBox(height: 2),
                                      // A long label (Timetable, Questions) on a narrow phone shrinks a little
                                      // instead of losing its end.
                                      FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Text(
                                          destinations[i].label,
                                          maxLines: 1,
                                          style: on ? text.labelMedium!.strong(color) : text.labelMedium!.medium(color),
                                        ),
                                      ),
                                    ],
                                  ),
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
                  final pressed = st.contains(WidgetState.pressed);
                  final hover = st.contains(WidgetState.hovered) || st.contains(WidgetState.focused) || pressed;
                  final fg = on ? p.accent : (hover ? p.ink : p.inkSoft);
                  return ConstrainedBox(
                    key: _key(i),
                    constraints: BoxConstraints(minWidth: context.ui.minTarget),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: pressed ? uPressedGround(p.accentSoft, p.ink) : (st.contains(WidgetState.focused) ? p.accentSoft : null),
                        border: Border(
                          bottom: BorderSide(color: on ? p.accent : Colors.transparent, width: context.ui.lineWidth * 2),
                        ),
                      ),
                      child: destinations[i].labelWidget(on ? text.labelLarge!.strong(fg) : text.labelLarge!.medium(fg)),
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
    return _navChrome(
      SizedBox(
        // The strip grows to the projector touch target; preferredSize stays the phone height.
        height: context.ui.minTarget > UContents.height ? context.ui.minTarget : UContents.height,
        child: MediaQuery.withClampedTextScaling(maxScaleFactor: 1.3, child: strip),
      ),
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
      return _navChrome(
        ColoredBox(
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
        ),
      );
    }
    return _navChrome(
      ColoredBox(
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
                    final pressed = st.contains(WidgetState.pressed);
                    final hover = st.contains(WidgetState.hovered) || st.contains(WidgetState.focused) || pressed;
                    final color = on ? p.accent : (hover ? p.ink : p.inkSoft);
                    return DecoratedBox(
                      decoration: BoxDecoration(
                        color: pressed ? uPressedGround(p.accentSoft, p.ink) : (st.contains(WidgetState.focused) ? p.accentSoft : null),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: ConstrainedBox(
                          constraints: BoxConstraints(minHeight: context.ui.minTarget),
                          child: Column(
                            children: [
                              // No pill behind the icon: hover darkens it, the selected one is ink-blue with a bar on
                              // the page side.
                              Container(
                                width: 80,
                                height: 30,
                                decoration: BoxDecoration(
                                  border: Border(
                                    right: BorderSide(color: on ? p.accent : Colors.transparent, width: context.ui.lineWidth + 2),
                                  ),
                                ),
                                child: IconTheme(
                                  data: IconThemeData(color: color, size: AppIconSize.lg),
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
                                  style: on ? text.labelSmall!.strong(color) : text.labelSmall!.medium(color),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }
}
