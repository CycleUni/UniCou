import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_icons.dart';
import '../../core/theme/typography.dart';
import '../../core/theme/ui_metrics.dart';
import 'button.dart';
import 'document_title.dart';
import 'keep_clear.dart';
import 'progress.dart';

/// The control at the far end of every top-level page's head (the account button), given once by the signed-in shell
/// around its pages. A page with a way back shows none. [UTopBar] places it; a page without a head (Home) places
/// [of] itself.
class UHeadEnd extends InheritedWidget {
  const UHeadEnd({super.key, required this.end, required super.child});

  final Widget? end;

  static Widget? of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<UHeadEnd>()?.end;

  @override
  bool updateShouldNotify(UHeadEnd oldWidget) => oldWidget.end != end;
}

/// The head of a page, laid out like the top of a handout rather than an app bar.
///
/// [large] (the default for [UPage] titles): a slim running-head row (back, actions) over a big serif title
/// and a hairline. As the page scrolls ([collapse] goes 0 → 1) the big title folds away and a small title
/// fades into the running head (centred on phones; left-aligned at the same start edge on windows wider
/// than 840 px), so a scrolled page keeps only a thin header.
/// Not [large] (full-screen forms, pages that pass a whole `topBar`): the running head alone, small centred
/// title. Shows a back button when the page can go back (unless [automaticallyImplyLeading] is false or a
/// [leading] is given).
/// With a [heading] instead of a [title]: the running head alone, without text; nothing at all when it has no
/// button to show either.
class UTopBar extends StatelessWidget implements PreferredSizeWidget {
  const UTopBar({
    super.key,
    this.title,
    this.heading,
    this.leading,
    this.actions = const [],
    this.automaticallyImplyLeading = true,
    this.bottom,
    this.backgroundColor,
    this.large = false,
    this.collapse,
  });

  final Widget? title;

  /// The page's name for screen readers when no [title] is shown (see [UPage.showTitle]).
  final String? heading;
  final Widget? leading;
  final List<Widget> actions;
  final bool automaticallyImplyLeading;

  /// A strip under the title (the course contents, a filter).
  final PreferredSizeWidget? bottom;
  final Color? backgroundColor;

  /// Big serif title under the running head (see the class doc).
  final bool large;

  /// How far the big title has folded away, 0 (open) to 1 (folded); null = stays open.
  final ValueListenable<double>? collapse;

  /// Height of the running-head row (back, small title, actions).
  static const height = 56.0;

  @override
  Size get preferredSize => Size.fromHeight(height + (bottom?.preferredSize.height ?? 0));

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final canPop = ModalRoute.of(context)?.impliesAppBarDismissal ?? false;
    final lead = leading ?? (automaticallyImplyLeading && canPop ? const UBackButton() : null);
    final hasTitle = title != null;
    // Top-level pages only: a page with a way back is not where the account button belongs.
    final end = lead == null ? UHeadEnd.of(context) : null;
    final actions = [...this.actions, ?end];
    // Nothing to press and nothing to read: no empty band and no rule, only the name.
    final bare = !hasTitle && heading != null && lead == null && actions.isEmpty;
    Widget head(double t) => bare ? _spokenHeading(1) : _head(context, lead, actions, large && hasTitle ? t : 1);
    // The head is chrome, not content: title and actions never join a text selection (actions are
    // buttons and already excluded; this covers the title text and any bottom strip).
    return SelectionContainer.disabled(
      child: Semantics(
        container: true,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: backgroundColor ?? c.paper,
            border: bare
                ? null
                : Border(
                    bottom: BorderSide(color: c.line, width: context.ui.lineWidth),
                  ),
          ),
          child: SafeArea(
            bottom: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (collapse == null || !large)
                  head(0)
                else
                  ValueListenableBuilder<double>(valueListenable: collapse!, builder: (_, t, _) => head(t)),
                ?bottom,
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// [heading], said but not shown. It takes up some room: a screen reader skips what has no size.
  Widget _spokenHeading(double height) => Semantics(
    container: true,
    header: true,
    label: heading,
    child: SizedBox(width: double.infinity, height: height),
  );

  /// The head at fold [t]. Open (t = 0) it is one line: back (if any), the big title, the actions. Folded
  /// (t = 1) it is the slim running head: back, a small title (centred on phones; aligned to the big title's
  /// start edge on windows wider than 840 px), the actions. In between the big line shrinks away under a
  /// running head that grows in; back and actions move across halfway, each fading.
  Widget _head(BuildContext context, Widget? lead, List<Widget> actions, double t) {
    final c = context.appColors;
    final text = Theme.of(context).textTheme;
    final width = MediaQuery.sizeOf(context).width;
    // Projector mode (×1.6 text): the big title keeps to one line.
    final oneLine = MediaQuery.textScalerOf(context).scale(10) > 14;
    // Wide windows keep the folded title aligned with the big title's start edge; phones centre it.
    final alignStart = large && width > 840;
    final up = t >= 0.5;
    Widget fade(double opacity, Widget child) => Opacity(opacity: opacity.clamp(0.0, 1.0), child: child);
    final leadBox = lead == null ? null : Padding(padding: const EdgeInsetsDirectional.only(start: 4), child: lead);
    final actionBox = Row(mainAxisSize: MainAxisSize.min, children: actions);
    final small = t <= 0.01
        ? null
        : Opacity(
            opacity: ((t - 0.4) / 0.6).clamp(0.0, 1.0),
            child: DefaultTextStyle(
              style: text.barTitle.tinted(c.ink),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: alignStart ? TextAlign.start : TextAlign.center,
              // The big title is the page heading; once it is gone the small one takes the role.
              child: Semantics(header: t >= 0.99, child: title ?? const SizedBox.shrink()),
            ),
          );
    final runningContent = alignStart
        ? Padding(
            padding: EdgeInsetsDirectional.fromSTEB(leadBox == null ? 20 : 0, 0, 4, 0),
            child: Row(
              children: [
                if (leadBox != null)
                  up
                      ? (t >= 0.99 ? leadBox : fade(2 * t - 1, leadBox))
                      // Its place only: until halfway the button itself is still on the big line.
                      : SizedBox(width: 4 + context.ui.minTarget),
                Expanded(
                  child: title == null && heading != null
                      ? _spokenHeading(24)
                      : Align(alignment: AlignmentDirectional.centerStart, child: small ?? const SizedBox.shrink()),
                ),
                if (up && actions.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: width * 0.65),
                    child: FittedBox(fit: BoxFit.scaleDown, child: t >= 0.99 ? actionBox : fade(2 * t - 1, actionBox)),
                  ),
                ],
              ],
            ),
          )
        : NavigationToolbar(
            leading: up && leadBox != null ? (t >= 0.99 ? leadBox : fade(2 * t - 1, leadBox)) : null,
            middle: title == null && heading != null ? _spokenHeading(24) : small,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [if (up) t >= 0.99 ? actionBox : fade(2 * t - 1, actionBox), const SizedBox(width: 4)],
            ),
            middleSpacing: 8,
          );
    final running = IconTheme.merge(
      data: IconThemeData(color: c.ink),
      child: runningContent,
    );
    if (t >= 0.99) return SizedBox(height: height, child: running);
    final big = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: height),
      child: Padding(
        padding: EdgeInsetsDirectional.fromSTEB(leadBox == null || up ? 20 : 0, 4, 4, 8),
        child: IconTheme.merge(
          data: IconThemeData(color: c.ink),
          child: Row(
            children: [
              if (!up && leadBox != null) fade(1 - 2 * t, leadBox),
              Expanded(
                child: Opacity(
                  opacity: (1 - t * 1.6).clamp(0.0, 1.0),
                  child: Semantics(
                    header: true,
                    child: DefaultTextStyle(
                      style: text.headlineSmall!.tinted(c.ink),
                      maxLines: oneLine ? 1 : 2,
                      overflow: TextOverflow.ellipsis,
                      child: title ?? const SizedBox.shrink(),
                    ),
                  ),
                ),
              ),
              if (!up && actions.isNotEmpty) ...[
                const SizedBox(width: 8),
                // Large text on a phone: the actions shrink rather than run off the edge.
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.65),
                  child: FittedBox(fit: BoxFit.scaleDown, child: fade(1 - 2 * t, actionBox)),
                ),
              ],
            ],
          ),
        ),
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRect(
          child: SizedBox(
            height: height * t,
            child: OverflowBox(alignment: Alignment.topCenter, minHeight: height, maxHeight: height, child: running),
          ),
        ),
        ClipRect(
          child: Align(alignment: Alignment.bottomLeft, heightFactor: 1 - t, child: big),
        ),
      ],
    );
  }
}

/// Back (pops the current route, or runs [onPressed]).
class UBackButton extends StatelessWidget {
  const UBackButton({super.key, this.onPressed});

  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => UIconButton(
    // A plain chevron: neither the platform-specific Android arrow nor the iOS one. Display size,
    // above the AppIconSize scale on purpose: it is the page's one way back.
    icon: AppIcons.chevronLeft,
    size: 28,
    tooltip: MaterialLocalizations.of(context).backButtonTooltip,
    onPressed: onPressed ?? () => Navigator.of(context).maybePop(),
  );
}

/// Close (✕) for full-screen pages that were opened like a dialog.
class UCloseButton extends StatelessWidget {
  const UCloseButton({super.key, this.onPressed});

  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => UIconButton(
    icon: AppIcons.x,
    tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
    onPressed: onPressed ?? () => Navigator.of(context).maybePop(),
  );
}

/// A page: paper ground, a head ([UTopBar], built from [title] / [leading] / [actions], or a whole [topBar]),
/// the [body] and an optional bottom bar. The engine's scaffold does the layout (keyboard, safe areas).
///
/// A head built from [title] is [UTopBar.large] (unless [largeTitle] is false or the page opens like a dialog
/// with a [UCloseButton]): the big serif title folds into the running head as the body scrolls. Main actions
/// go in [actions] as text buttons (`UButton.quiet` with an icon), not a floating button.
///
/// A page about one thing, whose body starts with that thing's own name, sets [showTitle] to false: "Exam" above
/// "Midterm" says nothing.
class UPage extends StatefulWidget {
  const UPage({
    super.key,
    required this.body,
    this.title,
    this.showTitle = true,
    this.leading,
    this.actions = const [],
    this.automaticallyImplyLeading = true,
    this.largeTitle = true,
    this.foldTitle = true,
    this.headerBottom,
    this.strip,
    this.topBar,
    this.bottomBar,
    this.backgroundColor,
    this.resizeToAvoidBottomInset,
    this.documentTitle,
    this.onRefresh,
  });

  final Widget body;
  final Widget? title;

  /// False: [title] still names the page (browser tab, screen readers) but is not drawn, whatever the body shows, so
  /// the head stays the same while the page loads or fails. Needs a text [title] or a [documentTitle].
  final bool showTitle;
  final Widget? leading;
  final List<Widget> actions;
  final bool automaticallyImplyLeading;

  /// Big title that folds away on scroll (see the class doc).
  final bool largeTitle;

  /// False: the big title stays where it is while the body scrolls (a title that is a control, like the timetable's term).
  final bool foldTitle;

  /// A strip under the head built from [title] (e.g. a course's contents).
  final PreferredSizeWidget? headerBottom;

  /// A fixed strip between the head and the body (e.g. the staff pages' switcher); does not scroll.
  final Widget? strip;

  /// Replaces the head built from [title], [leading] and [actions].
  final PreferredSizeWidget? topBar;
  final Widget? bottomBar;
  final Color? backgroundColor;
  final bool? resizeToAvoidBottomInset;

  /// Names the browser tab while this page is in front ("<title> · UniCou"). Defaults to the text of [title]
  /// (or of [topBar]'s title); pages without a text title pass it here.
  final String? documentTitle;

  /// What the desktop refresh command reads again on a page that is not pulled down, see [URefreshable].
  final Future<void> Function()? onRefresh;

  /// Scroll distance over which the big title folds away.
  static const collapseDistance = 56.0;

  static String? _textOf(Widget? w) => w is Text ? (w.data ?? w.textSpan?.toPlainText()) : null;

  @override
  State<UPage> createState() => _UPageState();
}

class _UPageState extends State<UPage> {
  final _collapse = ValueNotifier<double>(0);

  @override
  void dispose() {
    _collapse.dispose();
    super.dispose();
  }

  bool get _large => widget.largeTitle && widget.showTitle && widget.title != null && widget.leading is! UCloseButton;

  bool _onScroll(ScrollNotification n) {
    // The page's own vertical list (directly, or one level in, e.g. under a horizontal pager).
    if (n.depth > 1 || n.metrics.axis != Axis.vertical) return false;
    if (n is ScrollUpdateNotification || n is ScrollEndNotification) {
      final m = n.metrics;
      // Fold only when the body can scroll well past the fold: a list barely taller than the screen would
      // leave the title stuck half-folded. The room is measured as if the head were open (folding the head
      // makes the viewport taller and the scroll range shorter).
      final room = m.maxScrollExtent - m.minScrollExtent + _collapse.value * UPage.collapseDistance;
      _collapse.value = room < UPage.collapseDistance * 2 ? 0 : ((m.pixels - m.minScrollExtent) / UPage.collapseDistance).clamp(0.0, 1.0);
    }
    return false;
  }

  /// The status strip of an iPhone Duo and the camera of a phone on its side are beside the page (SDD §22.84).
  static Widget _clearOfSides(Widget child) => SafeArea(top: false, bottom: false, child: child);

  @override
  Widget build(BuildContext context) {
    final w = widget;
    final large = _large;
    final folds = large && w.foldTitle;
    final top = w.topBar;
    final name = w.documentTitle ?? UPage._textOf(w.title) ?? (top is UTopBar ? UPage._textOf(top.title) : null);
    assert(w.showTitle || name != null, 'A page that does not show its title still needs a name.');
    final bar =
        w.topBar ??
        (w.title == null && w.leading == null && w.actions.isEmpty && w.headerBottom == null
            ? null
            : UTopBar(
                title: w.showTitle ? w.title : null,
                heading: w.showTitle ? null : name,
                leading: w.leading,
                actions: w.actions,
                automaticallyImplyLeading: w.automaticallyImplyLeading,
                bottom: w.headerBottom,
                large: large,
                collapse: folds ? _collapse : null,
              ));
    final body = URefreshable(
      onRefresh: w.onRefresh,
      child: _clearOfSides(folds ? NotificationListener<ScrollNotification>(onNotification: _onScroll, child: w.body) : w.body),
    );
    return UDocumentTitle(
      title: name,
      child: Scaffold(
        body: bar == null
            ? body
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  bar,
                  // The strip is chrome (a switcher), like the head: never part of a text selection.
                  if (w.strip != null) SelectionContainer.disabled(child: _clearOfSides(w.strip!)),
                  Expanded(
                    child: MediaQuery.removePadding(context: context, removeTop: true, child: body),
                  ),
                ],
              ),
        bottomNavigationBar: w.bottomBar == null ? null : UKeepClear(child: w.bottomBar!),
        backgroundColor: w.backgroundColor ?? context.appColors.paper,
        resizeToAvoidBottomInset: w.resizeToAvoidBottomInset,
      ),
    );
  }
}

/// Pull down to refresh, drawn as ink rather than a spinner: as the page is pulled past its top a line grows out
/// from the middle along the head's rule; once it reaches both edges, letting go reloads, and while that runs a
/// short stroke travels along the line.
class URefresh extends StatefulWidget {
  const URefresh({super.key, required this.onRefresh, required this.child});

  final Future<void> Function() onRefresh;
  final Widget child;

  /// How far past the top the page must be pulled to reload.
  static const trigger = 64.0;

  @override
  State<URefresh> createState() => _URefreshState();
}

/// Something that every [URefresh] below reads again along with its own page, without waiting for it: what the frame around the pages
/// shows (the notice of a course).
class URefreshAlso extends InheritedWidget {
  const URefreshAlso({super.key, required this.onRefresh, required super.child});

  final VoidCallback onRefresh;

  @override
  bool updateShouldNotify(URefreshAlso old) => false;
}

class _URefreshState extends State<URefresh> with SingleTickerProviderStateMixin {
  final _pull = ValueNotifier<double>(0);
  late final _run = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));
  var _armed = false;
  var _busy = false;

  @override
  void dispose() {
    _pull.dispose();
    _run.dispose();
    super.dispose();
  }

  bool _onScroll(ScrollNotification n) {
    if (n.depth != 0 || n.metrics.axis != Axis.vertical || _busy) return false;
    final over = n.metrics.minScrollExtent - n.metrics.pixels;
    final dragging = (n is ScrollUpdateNotification && n.dragDetails != null) || (n is OverscrollNotification && n.dragDetails != null);
    if (dragging) {
      // Bouncing pages report the pull as pixels above the top; clamping ones as overscroll.
      final pulled = n is OverscrollNotification ? _pull.value * URefresh.trigger - n.overscroll : over;
      _pull.value = (pulled / URefresh.trigger).clamp(0.0, 1.2);
      _armed = _pull.value >= 1;
    } else if (n is ScrollUpdateNotification || n is ScrollEndNotification) {
      if (_armed) {
        _start();
      } else if (over <= 0 || n is ScrollEndNotification) {
        _pull.value = over > 0 ? (over / URefresh.trigger).clamp(0.0, 1.0) : 0;
      }
    }
    return false;
  }

  Future<void> _start() async {
    _armed = false;
    setState(() => _busy = true);
    _pull.value = 1;
    if (!MediaQuery.disableAnimationsOf(context)) _run.repeat();
    context.getInheritedWidgetOfExactType<URefreshAlso>()?.onRefresh();
    try {
      await widget.onRefresh();
    } finally {
      if (mounted) {
        _run.stop();
        _pull.value = 0;
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final behavior = ScrollConfiguration.of(context);
    return Stack(
      children: [
        NotificationListener<ScrollNotification>(
          onNotification: _onScroll,
          // Short pages must still be pullable.
          child: ScrollConfiguration(
            behavior: behavior.copyWith(physics: AlwaysScrollableScrollPhysics(parent: behavior.getScrollPhysics(context))),
            child: widget.child,
          ),
        ),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: IgnorePointer(
            child: Semantics(
              liveRegion: true,
              label: _busy ? MaterialLocalizations.of(context).refreshIndicatorSemanticLabel : null,
              child: SizedBox(
                // The refresh line thickens with ui.lineWidth in projector mode (D45).
                height: context.ui.lineWidth * 2,
                child: AnimatedBuilder(
                  animation: Listenable.merge([_pull, _run]),
                  builder: (context, _) => CustomPaint(
                    painter: _InkLine(
                      pull: _pull.value.clamp(0.0, 1.0),
                      run: _busy && _run.isAnimating ? _run.value : null,
                      color: c.accent,
                      faint: c.line,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Read again by the desktop apps' refresh command (Ctrl+R / ⌘R, F5), for what is not pulled down ([URefresh] is
/// found by itself). [onRefresh] keeps what the person typed, chose or sorted; null: look further down.
class URefreshable extends StatelessWidget {
  const URefreshable({super.key, required this.onRefresh, required this.child});

  final Future<void> Function()? onRefresh;
  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

/// The refresh line: [pull] of it drawn out from the middle; while [run] is set, a short stroke sweeping across
/// a faint full line.
class _InkLine extends CustomPainter {
  _InkLine({required this.pull, required this.run, required this.color, required this.faint});

  final double pull;
  final double? run;
  final Color color;
  final Color faint;

  @override
  void paint(Canvas canvas, Size size) {
    if (pull <= 0) return;
    final h = size.height;
    if (run != null) {
      canvas.drawRect(Offset.zero & size, Paint()..color = faint);
      final seg = size.width * 0.3;
      final x = (size.width + seg) * Curves.easeInOut.transform(run!) - seg;
      canvas.drawRect(Rect.fromLTWH(x, 0, seg, h), Paint()..color = color);
      return;
    }
    final half = size.width / 2 * pull;
    // Faint while pulling, full ink once letting go would reload.
    canvas.drawRect(
      Rect.fromLTRB(size.width / 2 - half, 0, size.width / 2 + half, h),
      Paint()..color = pull >= 1 ? color : color.withValues(alpha: 0.45),
    );
  }

  @override
  bool shouldRepaint(_InkLine old) => old.pull != pull || old.run != run || old.color != color || old.faint != faint;
}

/// Centered spinner for a page or panel that is loading.
class ULoading extends StatelessWidget {
  const ULoading({super.key, this.padding = const EdgeInsets.all(32)});

  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(padding: padding, child: const USpinner()),
  );
}

/// Scrolling that feels the same on every platform: paper gives a little at the edge and settles back (the
/// rubber band, not Android's stretch or glow). Mouse drag deliberately does NOT scroll: it selects text
/// (root SelectionArea), and adding PointerDeviceKind.mouse to dragDevices would let Scrollable win the
/// gesture arena and break drag selection on desktop and the web.
class UScrollBehavior extends ScrollBehavior {
  const UScrollBehavior();

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) => const BouncingScrollPhysics();

  @override
  Widget buildOverscrollIndicator(BuildContext context, Widget child, ScrollableDetails details) => child;

  @override
  Set<PointerDeviceKind> get dragDevices => {...super.dragDevices, PointerDeviceKind.trackpad};
}
