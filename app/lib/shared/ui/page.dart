import 'dart:ui' show lerpDouble;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_icons.dart';
import '../../core/theme/ui_metrics.dart';
import 'button.dart';
import 'document_title.dart';
import 'progress.dart';

/// The head of a page, laid out like the top of a handout rather than an app bar.
///
/// [large] (the default for [UPage] titles): a slim running-head row (back, actions) over a big serif title
/// and a hairline. As the page scrolls ([collapse] goes 0 → 1) the big title folds away and a small centred
/// title fades into the running head, so a scrolled page keeps only a thin header.
/// Not [large] (full-screen forms, pages that pass a whole `topBar`): the running head alone, small centred
/// title. Shows a back button when the page can go back (unless [automaticallyImplyLeading] is false or a
/// [leading] is given).
class UTopBar extends StatelessWidget implements PreferredSizeWidget {
  const UTopBar({
    super.key,
    this.title,
    this.leading,
    this.actions = const [],
    this.automaticallyImplyLeading = true,
    this.bottom,
    this.backgroundColor,
    this.large = false,
    this.collapse,
  });

  final Widget? title;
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
    Widget head(double t) => _head(context, lead, large && hasTitle ? t : 1);
    return Semantics(
      container: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: backgroundColor ?? c.paper,
          border: Border(
            bottom: BorderSide(color: c.line, width: context.ui.lineWidth),
          ),
        ),
        child: SafeArea(
          bottom: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (collapse == null || !large) head(0) else ValueListenableBuilder<double>(valueListenable: collapse!, builder: (_, t, _) => head(t)),
              ?bottom,
            ],
          ),
        ),
      ),
    );
  }

  /// The running head and, while [t] < 1, the big title folding under it.
  Widget _head(BuildContext context, Widget? lead, double t) {
    final c = context.appColors;
    final text = Theme.of(context).textTheme;
    // Projector mode (×1.6 text): the big title keeps to one line.
    final oneLine = MediaQuery.textScalerOf(context).scale(10) > 14;
    final small = t <= 0.01
        ? null
        : Opacity(
            opacity: ((t - 0.4) / 0.6).clamp(0.0, 1.0),
            child: DefaultTextStyle(
              style: text.titleMedium!.copyWith(fontSize: 17, color: c.ink),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              // The big title is the page heading; once it is gone the small one takes the role.
              child: Semantics(header: t >= 0.99, child: title ?? const SizedBox.shrink()),
            ),
          );
    // Nothing in the running head (no back, no actions, no desktop menu laid over it): while the big title
    // is open the row is only a margin, and it opens up as the small title moves in.
    final menuPad = Theme.of(context).appBarTheme.actionsPadding?.horizontal ?? 0;
    final emptyRow = lead == null && actions.isEmpty && menuPad == 0;
    final row = SizedBox(
      height: emptyRow ? lerpDouble(12, height, t)! : height,
      child: IconTheme.merge(
        data: IconThemeData(color: c.ink),
        child: NavigationToolbar(
          leading: lead == null ? null : Padding(padding: const EdgeInsetsDirectional.only(start: 4), child: lead),
          middle: small,
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ...actions,
              // Desktop: room for the user menu laid over the end of this row (see AdaptiveScaffold).
              SizedBox(width: 4 + menuPad),
            ],
          ),
          middleSpacing: 8,
        ),
      ),
    );
    if (t >= 0.99) return row;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        row,
        ClipRect(
          child: Align(
            alignment: Alignment.bottomLeft,
            heightFactor: 1 - t,
            child: Opacity(
              opacity: (1 - t * 1.6).clamp(0.0, 1.0),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
                child: Semantics(
                  header: true,
                  child: DefaultTextStyle(
                    style: text.headlineSmall!.copyWith(color: c.ink),
                    maxLines: oneLine ? 1 : 2,
                    overflow: TextOverflow.ellipsis,
                    child: title ?? const SizedBox.shrink(),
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

/// Back (pops the current route, or runs [onPressed]).
class UBackButton extends StatelessWidget {
  const UBackButton({super.key, this.onPressed});

  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => UIconButton(
    // A plain chevron: neither the platform-specific Android arrow nor the iOS one.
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
class UPage extends StatefulWidget {
  const UPage({
    super.key,
    required this.body,
    this.title,
    this.leading,
    this.actions = const [],
    this.automaticallyImplyLeading = true,
    this.largeTitle = true,
    this.headerBottom,
    this.topBar,
    this.bottomBar,
    this.backgroundColor,
    this.resizeToAvoidBottomInset,
    this.documentTitle,
  });

  final Widget body;
  final Widget? title;
  final Widget? leading;
  final List<Widget> actions;
  final bool automaticallyImplyLeading;

  /// Big title that folds away on scroll (see the class doc).
  final bool largeTitle;

  /// A strip under the head built from [title] (e.g. a course's contents).
  final PreferredSizeWidget? headerBottom;

  /// Replaces the head built from [title], [leading] and [actions].
  final PreferredSizeWidget? topBar;
  final Widget? bottomBar;
  final Color? backgroundColor;
  final bool? resizeToAvoidBottomInset;

  /// Names the browser tab while this page is in front ("<title> · UniCou"). Defaults to the text of [title]
  /// (or of [topBar]'s title); pages without a text title pass it here.
  final String? documentTitle;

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

  bool get _large => widget.largeTitle && widget.title != null && widget.leading is! UCloseButton;

  bool _onScroll(ScrollNotification n) {
    // The page's own vertical list (directly, or one level in, e.g. under a horizontal pager).
    if (n.depth > 1 || n.metrics.axis != Axis.vertical) return false;
    if (n is ScrollUpdateNotification || n is ScrollEndNotification) {
      final m = n.metrics;
      // Fold only when the body can scroll well past the fold: a list barely taller than the screen would
      // leave the title stuck half-folded. The room is measured as if the head were open (folding the head
      // makes the viewport taller and the scroll range shorter).
      final room = m.maxScrollExtent - m.minScrollExtent + _collapse.value * UPage.collapseDistance;
      _collapse.value = room < UPage.collapseDistance * 2
          ? 0
          : ((m.pixels - m.minScrollExtent) / UPage.collapseDistance).clamp(0.0, 1.0);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final w = widget;
    final large = _large;
    final bar =
        w.topBar ??
        (w.title == null && w.leading == null && w.actions.isEmpty && w.headerBottom == null
            ? null
            : UTopBar(
                title: w.title,
                leading: w.leading,
                actions: w.actions,
                automaticallyImplyLeading: w.automaticallyImplyLeading,
                bottom: w.headerBottom,
                large: large,
                collapse: large ? _collapse : null,
              ));
    final top = w.topBar;
    final name = w.documentTitle ?? UPage._textOf(w.title) ?? (top is UTopBar ? UPage._textOf(top.title) : null);
    final body = large ? NotificationListener<ScrollNotification>(onNotification: _onScroll, child: w.body) : w.body;
    return UDocumentTitle(
      title: name,
      child: Scaffold(
        body: bar == null
            ? body
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  bar,
                  Expanded(
                    child: MediaQuery.removePadding(context: context, removeTop: true, child: body),
                  ),
                ],
              ),
        bottomNavigationBar: w.bottomBar,
        backgroundColor: w.backgroundColor ?? context.appColors.paper,
        resizeToAvoidBottomInset: w.resizeToAvoidBottomInset,
      ),
    );
  }
}

/// Pull down to refresh: the engine's gesture, drawn as an ink-blue arc on paper.
class URefresh extends StatelessWidget {
  const URefresh({super.key, required this.onRefresh, required this.child});

  final Future<void> Function() onRefresh;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    return RefreshIndicator(onRefresh: onRefresh, color: c.accent, backgroundColor: c.raised, elevation: 0, strokeWidth: 2.5, child: child);
  }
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
/// rubber band, not Android's stretch or glow), and mouse / trackpad drags scroll on desktop and the web.
class UScrollBehavior extends ScrollBehavior {
  const UScrollBehavior();

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) => const BouncingScrollPhysics();

  @override
  Widget buildOverscrollIndicator(BuildContext context, Widget child, ScrollableDetails details) => child;

  @override
  Set<PointerDeviceKind> get dragDevices => {...super.dragDevices, PointerDeviceKind.trackpad};
}
